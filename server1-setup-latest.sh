#!/bin/bash
# ════════════════════════════════════════════════════════════════════════
#  AARVITEX — Server 1 (App Server) Setup Script — Java 21 edition
#  Tools: Java 21, Maven 3.10.2, Git, Tomcat 9.0.124,
#         SonarQube Community Build 26.11, Nexus 3.98.3
#
#  Usage: Paste into EC2 User Data OR run manually:
#         chmod +x server1-setup.sh && sudo ./server1-setup.sh
#
#  Logs:  /var/log/user-data.log
#  EC2:   t3.large (8 GB RAM) | Amazon Linux 2023 | 30 GB gp3
#  Ports: 8080 (Tomcat), 9000 (SonarQube), 8081 (Nexus)
# ════════════════════════════════════════════════════════════════════════
set -e
exec > /var/log/user-data.log 2>&1

# ── Change these before running ─────────────────────────────
REPO_URL="https://github.com/Aarvitexsathya/aarvitex-webapp.git"
TOMCAT_ADMIN_PASS="Aarvitex@123"     # browser user: aarvitex (manager-gui)
TOMCAT_JENKINS_PASS="Aarvitex@123"  # Jenkins user: jenkins (manager-script)

# ── Versions (same as the class guides) ─────────────────────
MAVEN_VERSION="3.10.2"
TOMCAT_VERSION="9.0.124"
SONAR_VERSION="26.11.0.134175"
NEXUS_VERSION="3.98.3-01"
JAVA_HOME_PATH="/usr/lib/jvm/java-21-amazon-corretto"
TOMCAT_HOME="/opt/apache-tomcat-${TOMCAT_VERSION}"

# ── Step 1: System Update ───────────────────────────────────
dnf update -y
dnf install -y wget unzip tar gzip perl

# ── Step 2: Install Java 21 (Amazon Corretto) ──────────────
dnf install -y java-21-amazon-corretto-devel
java -version

# ── Step 3: Install Maven ───────────────────────────────────
echo ">>> Installing Apache Maven ${MAVEN_VERSION}..."
cd /opt
# archive.apache.org keeps every version (dlcdn only keeps the newest)
wget -q "https://archive.apache.org/dist/maven/maven-3/${MAVEN_VERSION}/binaries/apache-maven-${MAVEN_VERSION}-bin.tar.gz"
tar -xzf "apache-maven-${MAVEN_VERSION}-bin.tar.gz"
mv "apache-maven-${MAVEN_VERSION}" maven
rm -f "apache-maven-${MAVEN_VERSION}-bin.tar.gz"

cat > /etc/profile.d/java.sh << 'ENVEOF'
export JAVA_HOME=/usr/lib/jvm/java-21-amazon-corretto
export M2_HOME=/opt/maven
export SONAR_JAVA_PATH=$JAVA_HOME/bin/java
export PATH=$JAVA_HOME/bin:$M2_HOME/bin:$PATH
ENVEOF

source /etc/profile.d/java.sh
echo "JAVA_HOME=$JAVA_HOME"
mvn -version

# ── Step 4: Install Git + Clone Repo + Test Build ──────────
dnf install -y git
git --version

cd /opt
git clone "${REPO_URL}" aarvitex-webapp
cd /opt/aarvitex-webapp
mvn clean package
echo ">>> Build successful: $(ls -lh target/AarvitexWebApp.war)"

# ── Step 5: Install Tomcat (Port 8080) ─────────────────────
cd /opt
wget -q https://dlcdn.apache.org/tomcat/tomcat-9/v9.0.117/bin/apache-tomcat-9.0.117.tar.gz
tar -xzf apache-tomcat-9.0.117.tar.gz
rm -f apache-tomcat-9.0.117.tar.gz

# Make scripts executable
chmod u+x /opt/apache-tomcat-9.0.117/bin/*.sh

# Configure Manager Access (for Jenkins deploy later)
cat > /opt/apache-tomcat-9.0.117/conf/tomcat-users.xml << 'TCUSERS'
<?xml version="1.0" encoding="UTF-8"?>
<tomcat-users xmlns="http://tomcat.apache.org/xml"
              xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"
              xsi:schemaLocation="http://tomcat.apache.org/xml tomcat-users.xsd"
              version="1.0">
  <role rolename="manager-gui"/>
  <role rolename="manager-script"/>
  <role rolename="admin-gui"/>
  <user username="aarvitex" password="${TOMCAT_ADMIN_PASS}"
        roles="manager-gui,admin-gui,manager-status"/>
  <user username="jenkins" password="${TOMCAT_JENKINS_PASS}"
        roles="manager-script"/>
</tomcat-users>
TCUSERS

# Allow Remote Manager Access (so Jenkins on Server 2 can deploy)
cat > /opt/apache-tomcat-9.0.117/webapps/manager/META-INF/context.xml << 'CTXEOF'
<?xml version="1.0" encoding="UTF-8"?>
<Context antiResourceLocking="false" privileged="true">
  <!-- RemoteAddrValve removed to allow Jenkins remote deploy -->
</Context>
CTXEOF

# Also fix host-manager context
cat > /opt/apache-tomcat-9.0.117/webapps/host-manager/META-INF/context.xml << 'CTXEOF2'
<?xml version="1.0" encoding="UTF-8"?>
<Context antiResourceLocking="false" privileged="true">
</Context>
CTXEOF2

# Start Tomcat
/opt/apache-tomcat-9.0.117/bin/startup.sh

# Deploy WAR
cp /opt/aarvitex-webapp/target/AarvitexWebApp.war /opt/apache-tomcat-9.0.117/webapps/

# Allow remote Manager access (Jenkins deploys from Server 2):
# delete every <Valve .../> but keep the other lines in context.xml
for CTX in manager host-manager; do
  perl -0pi -e 's#\s*<Valve\b[^>]*/>##gs' "${TOMCAT_HOME}/webapps/${CTX}/META-INF/context.xml"
done

chmod u+x "${TOMCAT_HOME}"/bin/*.sh
chown -R ec2-user:ec2-user "${TOMCAT_HOME}"

cat > /etc/systemd/system/tomcat.service << TCSVC
[Unit]
Description=Apache Tomcat 9
After=network.target

[Service]
Type=forking
User=ec2-user
Group=ec2-user
Environment=JAVA_HOME=${JAVA_HOME_PATH}
Environment=CATALINA_HOME=${TOMCAT_HOME}
Environment=CATALINA_PID=${TOMCAT_HOME}/temp/tomcat.pid
ExecStart=${TOMCAT_HOME}/bin/startup.sh
ExecStop=${TOMCAT_HOME}/bin/shutdown.sh
SuccessExitStatus=143

[Install]
WantedBy=multi-user.target
TCSVC

systemctl daemon-reload
systemctl enable --now tomcat
cp /opt/aarvitex-webapp/target/AarvitexWebApp.war "${TOMCAT_HOME}/webapps/"
chown ec2-user:ec2-user "${TOMCAT_HOME}/webapps/AarvitexWebApp.war"
echo '>>> Tomcat installed — port 8080'

# ── Step 6: Install SonarQube (Port 9000) ──────────────────
cat > /etc/sysctl.d/99-sonarqube.conf << 'SYSEOF'
vm.max_map_count=524288
fs.file-max=131072
SYSEOF
sysctl --system

cat > /etc/security/limits.d/99-sonarqube.conf << 'LIMEOF'
sonar   -   nofile   131072
sonar   -   nproc    8192
LIMEOF

id sonar &>/dev/null || useradd sonar

cd /opt
wget -q "https://binaries.sonarsource.com/Distribution/sonarqube/sonarqube-${SONAR_VERSION}.zip"
unzip -q "sonarqube-${SONAR_VERSION}.zip"
mv "sonarqube-${SONAR_VERSION}" sonarqube
rm -f "sonarqube-${SONAR_VERSION}.zip"
chown -R sonar:sonar /opt/sonarqube

cat > /etc/systemd/system/sonarqube.service << SQSVC
[Unit]
Description=SonarQube Community Build
After=network.target

[Service]
Type=forking
User=sonar
Group=sonar
Environment=SONAR_JAVA_PATH=${JAVA_HOME_PATH}/bin/java
ExecStart=/opt/sonarqube/bin/linux-x86-64/sonar.sh start
ExecStop=/opt/sonarqube/bin/linux-x86-64/sonar.sh stop
LimitNOFILE=131072
LimitNPROC=8192
Restart=on-failure

[Install]
WantedBy=multi-user.target
SQSVC

systemctl daemon-reload
systemctl enable --now sonarqube
echo '>>> SonarQube installed — port 9000 (takes 1-2 min to start)'
echo '>>> Login: admin / admin — change it on first login (12+ chars, upper, lower, number, special)'

# ── Step 7: Install Nexus (Port 8081, bundled Java 21) ─────
id nexus &>/dev/null || useradd nexus

cd /opt
wget -q "https://download.sonatype.com/nexus/3/nexus-${NEXUS_VERSION}-linux-x86_64.tar.gz"
tar -xzf "nexus-${NEXUS_VERSION}-linux-x86_64.tar.gz"
mv "nexus-${NEXUS_VERSION}" nexus
rm -f "nexus-${NEXUS_VERSION}-linux-x86_64.tar.gz"
chown -R nexus:nexus /opt/nexus /opt/sonatype-work

cat > /etc/systemd/system/nexus.service << 'NXSVC'
[Unit]
Description=Sonatype Nexus Repository
After=network.target

[Service]
Type=forking
LimitNOFILE=65536
User=nexus
Group=nexus
ExecStart=/opt/nexus/bin/nexus start
ExecStop=/opt/nexus/bin/nexus stop
Restart=on-abort

[Install]
WantedBy=multi-user.target
NXSVC

systemctl daemon-reload
systemctl enable --now nexus
echo '>>> Nexus installed — port 8081 (takes 1-2 min to start)'

# ── Step 8: Summary ────────────────────────────────────────
echo "AARVITEX — Server 1 Setup Complete — $(date)"
java -version 2>&1 | head -1 | xargs -I{} echo "  [OK] Java      : {}"
mvn -version 2>&1 | head -1 | xargs -I{} echo "  [OK] Maven     : {}"
for SVC in tomcat sonarqube nexus; do
  echo "  [OK] ${SVC} : $(systemctl is-active ${SVC})"
done