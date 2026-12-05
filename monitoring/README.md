# Monitoring Stack — DevOps Academy

> 📖 **Deep dive:** every configuration file explained line by line, the
> exporters, the alerting pipeline and how the dashboards were made — see
> **[MONITORING.md](../MONITORING.md)**. This README is the quick reference.

Complete observability for the app and its host: **metrics collection (Prometheus) → alert evaluation & routing (Alertmanager) → visualization (Grafana)** — all running as containers managed by `docker-compose.yml`, with every config file in this folder.

---

## How the pieces fit

```
                 scrapes every 15s
   ┌──────────────────────────────────────────────┐
   │              PROMETHEUS  (:9090)             │
   │  prometheus/prometheus.yml — what to scrape  │
   │  prometheus/alerts.yml     — when to alert   │──┐
   └──────┬───────────────┬───────────────┬───────┘  │ sends fired alerts
          │               │               │          ▼
          ▼               ▼               ▼   ┌─────────────────────┐
   ┌────────────┐  ┌────────────┐  ┌────────────┐│  ALERTMANAGER 9093 │
   │   backend  │  │ exporters  │  │  cadvisor  ││  groups / routes / │
   │  /metrics  │  │ 9100/9113/ │  │   :8080    ││  inhibits alerts   │
   │            │  │ 9216       │  │            │└─────────────────────┘
   └────────────┘  └────────────┘  └────────────┘
          ▲
          │ queries (PromQL)
   ┌──────┴───────────────────────────────────────┐
   │        GRAFANA  (:3001 → :3000)              │
   │  provisioning/datasources — auto Prometheus  │
   │  provisioning/dashboards — auto dashboards   │
   │  https://devopsacademy.cloud-stacks.com/grafana/ │
   └──────────────────────────────────────────────┘
```

**Data flow:** exporters expose `/metrics` → Prometheus pulls them every 15s → Prometheus evaluates alert rules every 15s → fired alerts go to Alertmanager → Grafana visualizes everything via PromQL queries.

---

## Directory structure — what every file does

```
monitoring/
├── prometheus/
│   ├── prometheus.yml        # Scrape config: 7 jobs, 15s interval, alertmanager hookup
│   └── alerts.yml            # 26 alert rules in 4 groups (vm, app, container, mongodb)
├── alertmanager/
│   └── alertmanager.yml      # Alert routing: group by name+severity, critical faster,
│                             #   inhibit warnings when critical fires
└── grafana/
    └── provisioning/         # Mounted read-only into Grafana — zero-click setup:
        ├── datasources/
        │   └── datasource.yml      # Auto-register Prometheus as the default datasource
        └── dashboards/
            ├── dashboards.yml      # Auto-load every dashboard JSON from dashboards/json/
            └── json/               # The 4 dashboards (JSON — documented below)
```

### Where the containers mount these (from `docker-compose.yml`)

| Repo file | Inside container | Mode |
|-----------|------------------|------|
| `monitoring/prometheus/prometheus.yml` | `/etc/prometheus/prometheus.yml` | read-only |
| `monitoring/prometheus/alerts.yml` | `/etc/prometheus/alerts.yml` | read-only |
| `monitoring/alertmanager/alertmanager.yml` | `/etc/alertmanager/alertmanager.yml` | read-only |
| `monitoring/grafana/provisioning/` (whole tree) | `/etc/grafana/provisioning` | read-only |

Because everything is mounted **read-only at container start**, any config edit requires a restart:
```bash
docker restart devopsacademy-prometheus     # after prometheus.yml / alerts.yml edits
docker restart devopsacademy-alertmanager   # after alertmanager.yml edits
docker restart devopsacademy-grafana        # after provisioning changes
```

---

## Prometheus (`prometheus/prometheus.yml`)

- **Global:** scrape every 15s, evaluate alert rules every 15s
- **Alerting:** sends fired alerts to `alertmanager:9093` (compose network name)
- **Rule files:** `alerts.yml` (mounted next to it)

| Scrape job | Target | What it collects |
|------------|--------|------------------|
| `prometheus` | `localhost:9090` | Prometheus's own health |
| `node-exporter` | `node-exporter:9100` | Host/OS: CPU, RAM, disk, network, load, systemd |
| `backend` | `backend:3000/metrics` | Node.js API: request rate, latency histogram, errors, business metrics |
| `nginx` | `nginx-exporter:9113` | nginx connections/requests (via `stub_status`) |
| `mongodb` | `mongodb-exporter:9216` | MongoDB connections, ops, replication |
| `cadvisor` | `cadvisor:8080` | Per-container CPU, memory, network, disk, restarts |
| `manar-app-backend` | `manar-app-backend:3000/metrics` | ⚠️ **Leftover** — service not in this compose; always DOWN (see notes) |

## Alert rules (`prometheus/alerts.yml`) — 26 alerts in 4 groups

| Group | Alerts | Highlights |
|-------|--------|------------|
| `vm_alerts` | 11 | High CPU (>80% warn, >95% critical for 2m), memory (85/95%), disk >85%, **predictive** `DiskWillFillIn24Hours` (linear forecast on 6h of data), network >100 MB/s, disk I/O >90%, load/CPU >2, swap >80%, failed systemd units |
| `app_alerts` | 8 | Backend/nginx/MongoDB down (critical, 1m), p95 latency >2s, **5xx error rate >5%**, 4xx >25%, zero traffic for 15m, >500 concurrent connections |
| `container_alerts` | 4 | Per-container CPU >80%, memory >85% of limit, **restart loop** (>3 restarts/15m, critical), container gone >60s (critical) |
| `mongodb_alerts` | 3 | >100 connections, >1000 queries/s, replication lag >10s (critical) |

Every rule: `expr` (PromQL) + `for` (how long it must stay true) + `severity` (warning/critical) + annotations (summary/description with `{{ $value }}` interpolation).

## Alertmanager (`alertmanager/alertmanager.yml`)

- **Routing:** groups alerts by `alertname` + `severity`; waits 30s to batch, re-notifies every 5m
- **Escalation:** `critical` alerts route to a dedicated receiver and repeat every **1h** instead of 4h
- **Inhibition:** when a critical alert fires, matching warnings for the same alert/instance are silenced (no duplicate noise)
- ⚠️ **Both receivers have empty `webhook_configs: []`** — alerts fire and appear in the Alertmanager UI (:9093) but **no notifications are sent anywhere yet**. To actually get paged, add Slack/email/PagerDuty receiver config.

## Grafana provisioning

- **`datasources/datasource.yml`** — registers Prometheus (`http://prometheus:9090`) as the default datasource on startup; no manual setup
- **`dashboards/dashboards.yml`** — file provider that auto-loads every dashboard JSON under `dashboards/json/`
- **Login:** `GRAFANA_USER`/`GRAFANA_PASS` from the `.env` (defaults `admin` / `devops2026`) — sign-up disabled
- **URL:** https://devopsacademy.cloud-stacks.com/grafana/ (served from a sub-path via `GF_SERVER_ROOT_URL` + `GF_SERVER_SERVE_FROM_SUB_PATH=true`)

### The 4 dashboards (JSON — no comments possible in JSON, so documented here)

| File | Title | Panels | What it shows |
|------|-------|--------|---------------|
| `vm-system-dashboard.json` | DevOps Academy – VM System Metrics | 26 | The host (AWS t3.large): CPU/memory/disk/swap gauges, uptime, load, disk I/O + IOPS + latency, network traffic/packets/errors, TCP connections, file descriptors, processes |
| `app-business-dashboard.json` | DevOps Academy – Application & Business | 34 | Everything app-level: service status, req/s, error rate, latency p50/p95/p99 + by route, **business metrics (enrollments, approvals, pending, active courses, site visits)**, MongoDB ops, per-container CPU/mem/net/disk, Node.js event-loop lag & handles |
| `devopsacademy-dashboard.json` | DevOps Academy – Infrastructure & App | 11 | Compact overview: CPU/mem/disk gauges, service status, req/s, p95 latency, network, Mongo connections |
| `manarapp-dashboard.json` | Manar App Dashboard | 9 | ⚠️ **Leftover** from another app — container metrics + visits for `manar-app-backend`, which isn't in this compose (stays empty) |

---

## Accessing the stack

| Service | URL | Reachable from internet? |
|---------|-----|--------------------------|
| Grafana | https://devopsacademy.cloud-stacks.com/grafana/ | ✅ Yes (via Cloudflare → nginx proxy) |
| Prometheus | `http://<EIP>:9090` | ❌ No — AWS SG only opens 22/80/443 (SSH tunnel: `ssh -L 9090:localhost:9090 ubuntu@<EIP>`) |
| Alertmanager | `http://<EIP>:9093` | ❌ No — same (compose publishes 9093, the SG blocks it) |

## ⚠️ Known notes

1. **Alerts go nowhere** — Alertmanager receivers are empty placeholders. Add a webhook/Slack/email receiver to actually get notified.
2. **`manar-app-backend` leftovers** — the scrape job and its dashboard reference a service that isn't deployed; Prometheus will show it permanently DOWN and the dashboard stays empty. Remove both, or deploy the service.
3. **Config changes need container restarts** — everything is mounted read-only at start (commands in the table above). Since `deploy.yml` recreates all containers, committed config changes also take effect on the next deploy.
