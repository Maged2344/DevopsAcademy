#!/bin/bash
# ============================================================================
# USER DATA (cloud-init) — runs ONCE on the EC2 instance's first boot
#
# HOW IT'S WIRED:
#   main.tf renders this file with the docker_registry variable, base64-
#   encodes it, and passes it to the EC2 instance. AWS executes it as root
#   at boot — output is logged to /var/log/cloud-init-output.log on the
#   instance (check there if first-boot setup seems to have failed).
#
# WHAT IT DOES:
#   1. Updates + upgrades apt packages
#   2. Installs system tools (curl, git, htop, build-essential…)
#   3. Installs Docker (official get.docker.com script)
#   4. Installs Docker Compose (standalone binary)
#   5. Adds the ubuntu user to the docker group (no sudo for docker)
#   6. Creates persistent data directories (/data/…)
#   7. If an extra EBS volume is attached (/dev/sdf — from the storage
#      module): formats it, mounts it at /mnt/data, persists in fstab
#   8. Enables + starts the Docker service
# ============================================================================

set -e

# DevOps Academy Docker Deployment Script
# This script installs Docker, Docker Compose, and deploys the infrastructure

echo "==============================================="
echo "DevOps Academy Infrastructure Initialization"
echo "==============================================="

# --- 1-2. SYSTEM UPDATE + TOOLS ---
apt-get update
apt-get upgrade -y

apt-get install -y \
    curl \
    wget \
    git \
    vim \
    htop \
    net-tools \
    build-essential

# --- 3. DOCKER ENGINE — official convenience script (latest stable) ---
curl -fsSL https://get.docker.com -o get-docker.sh
sudo sh get-docker.sh
rm get-docker.sh

# --- 4. DOCKER COMPOSE — standalone binary (docker-compose CLI v1 style) ---
curl -fsSL https://github.com/docker/compose/releases/latest/download/docker-compose-$(uname -s)-$(uname -m) -o /usr/local/bin/docker-compose
chmod +x /usr/local/bin/docker-compose

# Verify installations
echo "Docker version:"
docker --version

echo "Docker Compose version:"
docker-compose --version

# --- 5. PERMISSIONS — ubuntu user can run docker without sudo ---
usermod -aG docker ubuntu || true

# --- 6. PERSISTENT DATA DIRECTORIES ---
mkdir -p /data/prometheus
mkdir -p /data/grafana
mkdir -p /data/mongo
mkdir -p /data/app

# Set permissions
chmod -R 755 /data

# --- 7. EXTRA EBS VOLUME (attached by the storage module as /dev/sdf) ---
if [ -b /dev/sdf ] || [ -b /dev/vdb ] || [ -b /dev/sdc ] || [ -b /dev/xvdf ]; then
    echo "Storage volume detected, formatting..."

    # Determine which device to use
    DEVICE=""
    for dev in /dev/sdf /dev/vdb /dev/sdc /dev/xvdf; do
        if [ -b "$dev" ]; then
            DEVICE=$dev
            break
        fi
    done

    if [ ! -z "$DEVICE" ]; then
        # Format + mount + persist across reboots (nofail = boot even if missing)
        mkfs.ext4 -F $DEVICE

        mkdir -p /mnt/data
        mount $DEVICE /mnt/data

        echo "$DEVICE /mnt/data ext4 defaults,nofail 0 0" >> /etc/fstab

        # Create directories on mounted volume
        mkdir -p /mnt/data/docker
        chmod -R 755 /mnt/data
    fi
fi

# --- 8. START DOCKER ---
systemctl enable docker
systemctl start docker

echo "==============================================="
echo "Docker installation and configuration complete!"
echo "==============================================="
echo ""
echo "Next steps:"
echo "1. Clone the repository"
echo "2. Deploy Docker Compose stack:"
echo "   cd /path/to/devopsacademy"
echo "   docker-compose up -d"
echo ""
echo "Volumes:"
echo "- Prometheus data: /data/prometheus"
echo "- Grafana data: /data/grafana"
echo "- MongoDB data: /data/mongo"
echo "- Application data: /data/app"
echo "- Additional storage: /mnt/data (if attached)"
