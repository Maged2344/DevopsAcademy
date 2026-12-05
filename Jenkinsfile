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
//        (the Jenkins workspace copies fresh code to /home/ubuntu/devopsacademy
//         and recreates only the containers that changed — mongo & the
//         monitoring stack keep running, no down/no --no-cache)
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
        // (the production directory on this same machine) and roll out the
        // new images WITHOUT stopping the rest of the stack.
        //
        // Why no `down`: containers run from baked images, not these source
        // files, so copying while everything is up is safe. `down` would kill
        // mongo + the whole monitoring stack → full outage for the length of
        // the build. Instead `up -d --build` rebuilds only the images whose
        // inputs changed and recreates ONLY those containers (web + backend)
        // — mongo, prometheus, grafana, alertmanager and the exporters keep
        // running untouched. No --no-cache either: the layer cache is
        // content-addressed, so unchanged layers are reused (fast) and
        // changed code still produces fresh layers.
        // --------------------------------------------------------------
        stage('Deploy') {
            steps {
                sh '''
                    DEPLOY_DIR=/home/ubuntu/devopsacademy
                    WS_DIR=$PWD          # Jenkins workspace (before any cd)

                    # ---- sync fresh code (stack stays UP) ----
                    # Wipe only the copied code dirs so stale files can't
                    # linger. .env, ssl/ and the docker volumes survive.
                    cd $DEPLOY_DIR
                    rm -rf frontend backend nginx monitoring
                    cd $WS_DIR
                    cp docker-compose.yml $DEPLOY_DIR/docker-compose.yml
                    cp -r backend frontend nginx monitoring $DEPLOY_DIR/

                    # ---- roll out: recreate only what changed ----
                    cd $DEPLOY_DIR
                    docker compose up -d --build   # build + recreate changed containers only
                    docker image prune -f          # delete dangling old images
                '''
            }
        }
    }

    // --------------------------------------------------------------
    // POST — outcome messages
    // --------------------------------------------------------------
    post {
        success {
            echo 'Deployment successful! Site is live at https://devopsacademy1.cloud-stacks.com'
        }
        failure {
            echo 'Deployment failed. Check the logs.'
        }
    }
}
