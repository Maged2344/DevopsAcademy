# 🤖 GitHub Automation (`.github/`)

This folder holds GitHub-specific configuration for the repository.

```
.github/
└── workflows/
    └── deploy.yml    # CI/CD pipeline: build Docker images and deploy to AWS
```

---

## What lives here

| Path | Purpose |
|------|---------|
| `workflows/` | GitHub Actions workflow definitions (CI/CD pipelines) |
| `workflows/deploy.yml` | The build-and-deploy pipeline for the DevOps Academy app |

> **Note:** Files in this folder must live under the exact name `.github` — GitHub only reads automation config from this directory.

---

## The `deploy.yml` workflow

**What it does, end to end:**

1. **Trigger** — runs *manually only* (`workflow_dispatch`). Go to the repo on GitHub → **Actions** → *Build and Deploy* → **Run workflow**. It is intentionally not triggered by pushes, because the Jenkins pipeline handles push-triggered deployments.
2. **Checkout** — clones this repository into the GitHub Actions runner.
3. **Docker Hub login** — authenticates using repository secrets so images can be pushed.
4. **Build & push images** — builds the two production images exactly as `docker-compose.yml` defines them:
   - `magedmohamed/devopsacademy-web` — nginx frontend (build context: repo root, Dockerfile: `frontend/Dockerfile`)
   - `magedmohamed/devopsacademy-backend` — Node.js API (build context: `backend/`, Dockerfile: `backend/Dockerfile`)

   Each is pushed with two tags: `latest` and the commit SHA (for rollback).
5. **Deploy to AWS EC2** — SSHes into the production server and runs:
   ```bash
   docker compose pull              # pull the freshly pushed images
   docker compose up -d --force-recreate   # recreate containers from the new images
   docker image prune -f            # clean up dangling old images
   ```

### Required repository secrets

Set these in **GitHub → Settings → Secrets and variables → Actions**:

| Secret | Value |
|--------|-------|
| `DOCKERHUB_USERNAME` | Docker Hub username (e.g. `magedmohamed`) |
| `DOCKERHUB_TOKEN` | Docker Hub access token (Account Settings → Security → Access Tokens) |
| `VM_HOST` | EC2 public IP: `3.140.157.247` |
| `VM_SSH_KEY` | The **private** SSH key (`~/.ssh/id_ed25519` content) allowed to log in as `ubuntu` on the EC2 instance |

### How this relates to the other deploy paths

| Method | Trigger | Defined in |
|--------|---------|-----------|
| **Jenkins** (primary) | Automatic on every push to `main` (SCM polling) | `/Jenkinsfile` |
| **GitHub Actions** (this folder) | Manual dispatch | `/.github/workflows/deploy.yml` |
| **Manual** | You run it yourself | See `DEPLOYMENT.md` (rsync + `docker compose up --build`) |

All three end in the same place: the Docker Compose stack running in `/home/ubuntu/devopsacademy/` on the EC2 instance.
