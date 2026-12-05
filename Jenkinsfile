// ============================================================================
// Jenkinsfile — DevOps Academy CI/CD Pipeline
//
// WHAT THIS PIPELINE DOES (high level):
//   Runs on the Jenkins server (installed on the EC2 VM by the ansible
//   jenkins role — see ansible/roles/jenkins) and watches
//   GitHub. On every push to main it:
//     1. Clones the repository
//     2. Builds both production Docker images (web + backend)
//     3. Pushes them to Docker Hub (magedmohamed/devopsacademy-*)
//     4. SSHes... no — it deploys LOCALLY on the same machine Jenkins runs on
//        (the Jenkins workspace copies fresh code to /home/ubuntu/devopsacademy,
//         rebuilds the stack with --no-cache, and brings it up)
//
// TRIGGER: pollSCM every minute — this is why the GitHub Actions workflow
// (.github/workflows/deploy.yml) is manual-only: it would deploy twice.
//
// REQUIRED JENKINS CONFIG:
//   - A credential with ID "dockerhub-credentials" (username + Docker Hub
//     access token) — Credentials → System → Global → Add Credentials
//
// Full documentation: README.md / DEPLOYMENT.md
// ============================================================================

pipeline {
    agent any          // run on any available Jenkins agent

    environment {
        // Injects the Docker Hub credential set into env vars:
        //   DOCKERHUB_CREDENTIALS_USR (username)
        //   DOCKERHUB_CREDENTIALS_PSW (password/token) — masked in logs
        DOCKERHUB_CREDENTIALS = credentials('dockerhub-credentials')
    }

    triggers {
        pollSCM('* * * * *')  // Poll GitHub every minute for changes → auto-deploy on push
    }

    stages {
        // --------------------------------------------------------------
        // STAGE 1 — CLONE: fetch the latest main branch from GitHub
        // --------------------------------------------------------------
        stage('Clone Repository') {
            steps {
                git branch: 'main', url: 'https://github.com/Maged2344/DevopsAcademy.git'
            }
        }

        // --------------------------------------------------------------
        // STAGE 2 — BUILD: build BOTH images exactly as docker-compose.yml
        // defines them (web from repo root + frontend/Dockerfile, backend
        // from ./backend). Uses cache — fast on unchanged layers.
        //
        // NOTE: compose interpolates env BEFORE parsing services, so the
        // fail-fast guards (JWT_SECRET/GRAFANA_PASS with :?) abort `build`
        // too — even though NO secrets are used at image build time (runtime
        // env comes from the deploy dir's real .env, and this workspace is a
        // bare git clone with no .env). A throwaway env file satisfies
        // interpolation for this stage only; it never reaches a container.
        // --------------------------------------------------------------
        stage('Build Docker Image') {
            steps {
                sh '''
                    printf 'JWT_SECRET=ci-build-placeholder\\nGRAFANA_PASS=ci-build-placeholder\\n' > .env.build
                    docker compose --env-file .env.build build
                    rm -f .env.build
                '''
            }
        }

        // --------------------------------------------------------------
        // STAGE 3 — PUSH: login to Docker Hub with the Jenkins credential
        // and push both :latest tags. retry(3) handles transient Docker
        // Hub failures (rate limits, network blips).
        // --------------------------------------------------------------
        stage('Push to Docker Hub') {
            steps {
                retry(3) {
                    sh '''
                        echo "$DOCKERHUB_CREDENTIALS_PSW" | docker login -u "$DOCKERHUB_CREDENTIALS_USR" --password-stdin
                        docker push magedmohamed/devopsacademy-web:latest
                        docker push magedmohamed/devopsacademy-backend:latest
                        docker logout
                    '''
                }
            }
        }

        // --------------------------------------------------------------
        // STAGE 4 — DEPLOY: sync fresh code into /home/ubuntu/devopsacademy
        // (the production directory on this same machine) and restart the
        // stack with the newly built images.
        // --------------------------------------------------------------
        stage('Deploy') {
            steps {
                sh '''
                    DEPLOY_DIR=/home/ubuntu/devopsacademy

                    cd $DEPLOY_DIR

                    # Stop running containers first (releases bind mounts)
                    docker compose down || true

                    # Clean old files (keep ssl/ and docker volumes)
                    # — removes every copied code dir so stale files can't linger
                    rm -rf $DEPLOY_DIR/frontend $DEPLOY_DIR/backend $DEPLOY_DIR/nginx
                    docker run --rm -v $DEPLOY_DIR/monitoring:/mnt alpine sh -c "rm -rf /mnt/*" 2>/dev/null || true
                    rm -rf $DEPLOY_DIR/monitoring
                    rm -f $DEPLOY_DIR/index.html $DEPLOY_DIR/admin.html $DEPLOY_DIR/course.html
                    rm -f $DEPLOY_DIR/script.js $DEPLOY_DIR/styles.css $DEPLOY_DIR/logo.png
                    rm -f $DEPLOY_DIR/nginx.conf $DEPLOY_DIR/Dockerfile

                    cd $OLDPWD

                    # Copy fresh project structure
                    # (NOTE: .env, ssl/, and the letsencrypt mount survive —
                    #  secrets and certs are NOT wiped by this cleanup)
                    cp docker-compose.yml $DEPLOY_DIR/docker-compose.yml
                    cp -r backend $DEPLOY_DIR/backend
                    cp -r frontend $DEPLOY_DIR/frontend
                    cp -r nginx $DEPLOY_DIR/nginx
                    cp -r monitoring $DEPLOY_DIR/monitoring

                    cd $DEPLOY_DIR
                    docker compose build --no-cache   # force-rebuild: guarantee fresh layers
                    docker compose up -d              # start the whole stack detached
                    docker image prune -f             # delete dangling old images
                '''
            }
        }
    }

    // --------------------------------------------------------------
    // POST — outcome messages
    // --------------------------------------------------------------
    post {
        success {
            echo 'Deployment successful! Site is live at https://devopsacademy.cloud-stacks.com'
        }
        failure {
            echo 'Deployment failed. Check the logs.'
        }
    }
}
