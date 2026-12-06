#!/bin/bash
# ════════════════════════════════════════════════════════════════════════
#  AARVITEX — Server 2 (Jenkins + Docker Server) Complete Setup Script
#
#  Tools Installed:
#    Step 1  — System Update
#    Step 2  — Java 21 (Amazon Corretto)  — Jenkins requirement
#    Step 3  — Jenkins LTS                — port 8080
#    Step 4  — Git + Clone Webapp Repo
#    Step 5  — Docker Engine              — for container builds
#    Step 6  — AWS CLI v2                 — for ECR push + EKS access
#    Step 7  — kubectl                    — for Kubernetes deployments
#    Step 8  — eksctl                     — for EKS cluster creation
#    Step 9  — Helm                       — REQUIRED by Jenkinsfile Stage 11
#    Step 10 — Security Scanners          — Snyk CLI binary + Checkov
#    Step 11 — Final validation           — verify everything is installed
#
#  Usage:
#    Paste into EC2 User Data  OR
#    chmod +x server2-setup.sh && sudo ./server2-setup.sh
#
#  Logs:   /var/log/aarvitex-setup.log
#  EC2:    t3.large (8 GB RAM) | Amazon Linux 2023 | 30 GB gp3
#  Ports:  8080 (Jenkins)
#
#  IMPORTANT — After running this script, do these MANUALLY (Section 9):
#    1. Open http://<Server2-IP>:8080 and complete Jenkins setup
#    2. Give Jenkins AWS access (IAM role, or aws configure for jenkins)
#    3. Run: eksctl create cluster ...
#    4. Copy kubeconfig for jenkins
#    5. Create a Jenkins Secret text credential with ID: snyk-token
# ════════════════════════════════════════════════════════════════════════
set -e
exec > >(tee -a /var/log/aarvitex-setup.log) 2>&1

REPO_URL="https://github.com/awsanddevops23/aarvitex-webapp-June_26.git"

echo ""
echo "AARVITEX — Server 2 Setup Starting"
echo "$(date)"
echo ""

# ── Step 1: System Update ──────────────────────────────────
echo ">>> [Step 1/11] System update..."
dnf update -y
dnf install -y wget unzip tar git fontconfig
if ! dnf install -y curl; then
  echo ">>> curl install failed due to package conflicts; retrying with --allowerasing"
  dnf install -y curl --allowerasing
fi
echo ">>> [Step 1/11] DONE"

# ── Step 2: Install Java 21 (Amazon Corretto) ──────────────
echo ">>> [Step 2/11] Installing Java 21 (Amazon Corretto)..."
dnf install -y java-21-amazon-corretto-devel
JAVA_VER=$(java -version 2>&1 | head -1)
echo ">>> Java installed: $JAVA_VER"
echo ">>> [Step 2/11] DONE"

# ── Step 3: Install Jenkins LTS ────────────────────────────
# The repo moved to rpm-stable; the .repo file brings its own signing key
echo ">>> [Step 3/11] Installing Jenkins LTS..."
wget -O /etc/yum.repos.d/jenkins.repo \
    https://pkg.jenkins.io/rpm-stable/jenkins.repo
dnf install -y jenkins
systemctl daemon-reload
systemctl enable --now jenkins
echo ">>> Waiting 30 seconds for Jenkins to start..."
sleep 30
systemctl status jenkins --no-pager | head -5
echo ">>> [Step 3/11] DONE"

# ── Step 4: Git + Clone Webapp ─────────────────────────────
echo ">>> [Step 4/11] Cloning webapp..."
git --version
cd /opt
git clone "${REPO_URL}" aarvitex-webapp
echo ">>> Webapp cloned to /opt/aarvitex-webapp"
echo ">>> [Step 4/11] DONE"

# ── Step 5: Install Docker Engine ──────────────────────────
echo ">>> [Step 5/11] Installing Docker Engine..."
dnf install -y docker
systemctl enable --now docker
usermod -aG docker ec2-user
# CRITICAL: without this, every docker build fails with a permission error
usermod -aG docker jenkins
systemctl restart jenkins
echo ">>> Waiting 20 seconds for Jenkins to restart..."
sleep 20
DOCKER_VER=$(docker --version)
echo ">>> Docker installed: $DOCKER_VER"
docker run --rm hello-world 2>&1 | grep "Hello from Docker" && \
    echo ">>> Docker smoke test: PASSED" || \
    echo ">>> Docker smoke test: check logs"
echo ">>> [Step 5/11] DONE"

# ── Step 6: Install AWS CLI v2 ─────────────────────────────
echo ">>> [Step 6/11] Installing AWS CLI v2..."
cd /tmp
curl -s "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "awscliv2.zip"
unzip -q awscliv2.zip
./aws/install --update
rm -rf awscliv2.zip aws/
AWS_VER=$(aws --version)
echo ">>> AWS CLI installed: $AWS_VER"
echo ">>> NOTE: give Jenkins AWS access after this script (Section 9.1)"
echo ">>> [Step 6/11] DONE"

# ── Step 7: Install kubectl ────────────────────────────────
echo ">>> [Step 7/11] Installing kubectl..."
cd /tmp
KUBECTL_VERSION=$(curl -Ls https://dl.k8s.io/release/stable.txt)
curl -sLO "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/amd64/kubectl"
install -m 0755 kubectl /usr/local/bin/kubectl
rm -f kubectl
KUBECTL_VER=$(kubectl version --client 2>&1 | head -1)
echo ">>> kubectl installed: $KUBECTL_VER"
mkdir -p /var/lib/jenkins/.kube
chown -R jenkins:jenkins /var/lib/jenkins/.kube
echo ">>> [Step 7/11] DONE"

# ── Step 8: Install eksctl ─────────────────────────────────
# eksctl moved from weaveworks/eksctl to eksctl-io/eksctl
echo ">>> [Step 8/11] Installing eksctl..."
cd /tmp
curl -sL "https://github.com/eksctl-io/eksctl/releases/latest/download/eksctl_$(uname -s)_amd64.tar.gz" \
    | tar xz -C /tmp
install -m 0755 /tmp/eksctl /usr/local/bin/eksctl
rm -f /tmp/eksctl
EKSCTL_VER=$(eksctl version)
echo ">>> eksctl installed: $EKSCTL_VER"
echo ">>> [Step 8/11] DONE"

# ── Step 9: Install Helm ───────────────────────────────────
# REQUIRED — Jenkinsfile Stage 11 (Helm Deploy) calls `helm upgrade --install`
# directly on this server. Skip this and that stage fails with
# "helm: command not found". get-helm-3 installs the latest Helm 3.
echo ">>> [Step 9/11] Installing Helm..."
cd /tmp
curl -fsSL -o get_helm.sh https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3
chmod +x get_helm.sh
./get_helm.sh
rm -f get_helm.sh
HELM_VER=$(helm version --short)
echo ">>> Helm installed: $HELM_VER"
echo ">>> [Step 9/11] DONE"

# ── Step 10: Install Security Scanners (Snyk + Checkov) ────
# REQUIRED — the Jenkinsfile's Snyk and Checkov stages run these CLIs
# directly on this server.
echo ">>> [Step 10/11] Installing Security Scanners (Snyk + Checkov)..."

# Snyk: standalone Linux binary (no Node.js/npm needed)
curl -sL --compressed https://downloads.snyk.io/cli/stable/snyk-linux -o /tmp/snyk
install -m 0755 /tmp/snyk /usr/local/bin/snyk
rm -f /tmp/snyk

# Checkov: needs Python pip (Amazon Linux 2023 ships python3, not pip)
dnf install -y python3-pip
pip3 install checkov
# If pip put checkov in a per-user folder, link it where Jenkins can see it
if [ ! -x /usr/local/bin/checkov ] && [ -x /root/.local/bin/checkov ]; then
  ln -sf /root/.local/bin/checkov /usr/local/bin/checkov
fi

SNYK_VER=$(snyk --version)
CHECKOV_VER=$(checkov --version)
echo ">>> Snyk installed: $SNYK_VER"
echo ">>> Checkov installed: $CHECKOV_VER"

echo ">>> NOTE: Snyk needs an auth token for Jenkins (not interactive 'snyk auth')."
echo ">>>   1. Get token: https://app.snyk.io -> Account Settings -> API Token"
echo ">>>   2. Jenkins -> Credentials -> Add 'Secret text' with ID: snyk-token"
echo ">>>   Checkov needs no authentication - runs fully offline."
echo ">>> [Step 10/11] DONE"

# ── Step 11: Final Validation ──────────────────────────────
echo "AARVITEX — Server 2 Setup Complete"
echo "$(date)"
java -version 2>&1 | head -1 | xargs -I{} echo "  [OK] Java    : {}"
systemctl is-active jenkins | xargs -I{} echo "  [OK] Jenkins : {}"
git --version | xargs -I{} echo "  [OK] Git     : {}"
docker --version | xargs -I{} echo "  [OK] Docker  : {}"
aws --version | xargs -I{} echo "  [OK] AWS CLI : {}"
kubectl version --client 2>&1 | head -1 | xargs -I{} echo "  [OK] kubectl : {}"
eksctl version | xargs -I{} echo "  [OK] eksctl  : {}"
helm version --short | xargs -I{} echo "  [OK] Helm    : {}"
snyk --version | xargs -I{} echo "  [OK] Snyk    : {}"
checkov --version | xargs -I{} echo "  [OK] Checkov : {}"