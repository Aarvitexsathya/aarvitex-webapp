pipeline {
    agent any
 
    tools {
        maven 'Maven3'
    }
 
    environment {
        // ── Replace <Server1-Private-IP> with your actual Server 1 IP ──
        SONAR_URL      = 'http://98.88.25.142:9000'
        NEXUS_URL      = 'http://98.88.25.142:8081'
        NEXUS_REPO     = 'maven-snapshots'
        TOMCAT_URL     = 'http://98.88.25.142:8080'
        ARTIFACT_ID    = 'aarvitex-webapp'
        GROUP_ID       = 'com.aarvitex'
        VERSION        = '1.0-SNAPSHOT'
        PACKAGING      = 'war'
    }
 
    stages {
 
        // ═══ STAGE 1: GIT CHECKOUT ═══
        stage('Git Checkout') {
            steps {
                git branch: 'master',
                    credentialsId: 'github-creds',
                    url: 'https://github.com/Aarvitexsathya/aarvitex-webapp.git'
            }
        }
 
        // ═══ STAGE 2: MAVEN BUILD ═══
        stage('Maven Build') {
            steps {
                sh 'mvn clean package -DskipTests=false'
            }
            post {
                success {
                    archiveArtifacts artifacts: 'target/*.war'
                }
            }
        }
 
        // ═══ STAGE 3: SONARQUBE ANALYSIS ═══
        stage('SonarQube Analysis') {
            steps {
                withSonarQubeEnv('SonarQube') {
                    sh '''
                        mvn sonar:sonar \\
                          -Dsonar.projectKey=aarvitex-webapp \\
                          -Dsonar.projectName='Aarvitex WebApp' \\
                          -Dsonar.host.url=${SONAR_URL}
                    '''
                }
            }
        }
 
        stage4(' Upload to Nexus') {
            steps {
                // Same command as the Nexus session. Credentials come from
                // /var/lib/jenkins/.m2/settings.xml (Section 14).
                // 1.0-SNAPSHOT → maven-snapshots, 1.0 → maven-releases
                sh 'mvn deploy -DskipTests'
            }
        }
 
 
        // ═══ STAGE 5: DEPLOY TO TOMCAT ═══
        stage('Deploy to Tomcat') {
            steps {
                deploy adapters: [
                    tomcat9(
                        credentialsId: 'tomcat-creds',
                        path: '',
                        url: "${TOMCAT_URL}"
                    )
                ],
                contextPath: '/AarvitexWebApp',
                war: 'target/AarvitexWebApp.war'
            }
        }
    }
 
    // ═══ STAGE 6: POST-BUILD NOTIFICATIONS====
    post {
        success {
            echo 'Pipeline completed successfully!'
            echo "App live at: ${TOMCAT_URL}/AarvitexWebApp"
        }
        failure {
            echo 'Pipeline failed! Check console output.'
        }
    }
}
