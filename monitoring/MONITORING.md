# Monitoring — How It Works, Step by Step

Every container, every configuration file, every path, and the full journey of a
metric — from the exporter that produces it, through Prometheus, to the Grafana
panel and the alerting pipeline. Complements the quick reference in
[`monitoring/README.md`](monitoring/README.md); everything here reflects the
actual files in this repo.

---

## 0. The big picture — who pushes, who pulls

One thing to get right first, because it trips everyone up:

- **Prometheus PULLS.** It does *not* send anything to the exporters. Every 15s
  it dials each target's `/metrics` HTTP endpoint and copies the values.
- **Prometheus PUSHES alerts** — the only thing it pushes — to Alertmanager.
- **Grafana PULLS** from Prometheus: panels run PromQL queries against it.
- **Exporters TRANSLATE.** They speak "system" (kernel, Docker, Mongo, nginx)
  on one side and expose plain-text metrics over HTTP on the other.

```
                PULL  /metrics  every 15s
   ┌────────────────────────────────────────────────────┐
   │                                                    │
   │   PROMETHEUS :9090                                 │
   │   monitoring/prometheus/prometheus.yml → what to   │
   │   scrape · monitoring/prometheus/alerts.yml → when │
   │   to alert · TSDB in prometheus_data volume (30d)  │
   └───────┬──────────────┬──────────────┬──────────────┘
           │              │              │  PUSH fired alerts
           ▼              ▼              ▼  (POST /api/v2/alerts)
   ┌────────────┐  ┌────────────┐  ┌────────────┐   ┌──────────────────┐
   │  backend   │  │ 4 exporters│  │  cadvisor  │   │ ALERTMANAGER     │
   │ prom-client│  │ node/9100  │  │   :8080    │   │ :9093            │
   │ /metrics   │  │ nginx/9113 │  │ containers │   │ groups · routes ·│
   │ the app is │  │ mongo/9216 │  │  CPU/mem/  │   │ inhibits · would │
   │ an exporter│  │            │  │  net/disk  │   │ notify (none yet)│
   └────────────┘  └────────────┘  └────────────┘   └──────────────────┘
           ▲
           │ PromQL queries (Grafana queries server-side, "access: proxy")
   ┌───────┴────────────────────────────────────────────┐
   │   GRAFANA :3000 (host 127.0.0.1:3001)              │
   │   monitoring/grafana/provisioning/                 │
   │   ├─ datasources/datasource.yml → auto Prometheus  │
   │   └─ dashboards/ → auto-load 4 dashboard JSONs     │
   │   https://devopsacademy.cloud-stacks.com/grafana/  │
   └────────────────────────────────────────────────────┘
```

**One sentence:** exporters expose → Prometheus pulls & stores & evaluates
alerts → Alertmanager receives fired alerts → Grafana queries and draws.

---

## 1. The 8 containers

Defined in `docker-compose.yml` (§ "Monitoring Stack"). Nothing to install by
hand — Docker pulls the images.

| Container | Image | What it does | Port (in-network) | Host binding | Config file(s) |
|---|---|---|---|---|---|
| `devopsacademy-prometheus` | `prom/prometheus:latest` | Pulls + stores metrics, evaluates alerts | 9090 | `127.0.0.1:9090` | `monitoring/prometheus/prometheus.yml`, `alerts.yml` |
| `devopsacademy-grafana` | `grafana/grafana:latest` | Dashboards / visualization | 3000 | `127.0.0.1:3001` | `monitoring/grafana/provisioning/**` |
| `devopsacademy-node-exporter` | `prom/node-exporter:latest` | Host/OS metrics (CPU, RAM, disk, net, load, systemd) | 9100 | none | command flags in compose |
| `devopsacademy-cadvisor` | `gcr.io/cadvisor/cadvisor:latest` | Per-container metrics | 8080 | `127.0.0.1:8081` | none (auto-discovers) |
| `devopsacademy-mongodb-exporter` | `percona/mongodb_exporter:0.40` | Mongo metrics | 9216 | none | `MONGODB_URI` env |
| `devopsacademy-nginx-exporter` | `nginx/nginx-prometheus-exporter:latest` | Web-server metrics | 9113 | none | `-nginx.scrape-uri` flag |
| `devopsacademy-alertmanager` | `prom/alertmanager:latest` | Alert routing/dedup/inhibition | 9093 | `127.0.0.1:9093` | `monitoring/alertmanager/alertmanager.yml` |
| `devopsacademy-backend` | built from `backend/` | The app — **is its own exporter** | 3000 | via web | `backend/server.js` (prom-client) |

The exporters without host ports (node, nginx, mongo) are only reachable
**inside the compose network** — that's the security model: Prometheus reaches
them, the internet can't.

## 2. How it all starts (`docker compose up -d`)

What actually happens, in order:

1. **Images pulled** — `prom/prometheus`, `grafana/grafana`, `prom/node-exporter`,
   `nginx/nginx-prometheus-exporter`, `percona/mongodb_exporter:0.40`,
   `gcr.io/cadvisor`, `prom/alertmanager`. No builds needed for monitoring.
2. **Network** — compose creates the `devopsacademy_default` bridge network.
   Every service gets an internal DNS name = its service name. This is why
   Prometheus targets are literally `node-exporter:9100`, `backend:3000`…
3. **Config mounts (read-only)** — the `monitoring/` files are bind-mounted
   into the containers (`:ro`). They are the single source of truth.
4. **Volumes** — `prometheus_data` (30 days of time-series) and
   `grafana_data` (dashboards, users) survive recreation.
5. **Ports** — only loopback bindings on the host: `127.0.0.1:9090`,
   `:3001`, `:8081`, `:9093`. Never exposed.
6. **Order** — `depends_on` makes Grafana wait for Prometheus,
   nginx-exporter for `web`, mongodb-exporter for `mongo`.
7. **Prometheus boots** with its flags:
   ```yaml
   --config.file=/etc/prometheus/prometheus.yml
   --storage.tsdb.path=/prometheus
   --storage.tsdb.retention.time=30d
   --web.enable-lifecycle        # allows POST /-/reload for config reloads
   ```
   It reads the scrape config, loads `alerts.yml`, and starts the 15s loop.
8. **Grafana boots** → scans `/etc/grafana/provisioning` → auto-registers the
   Prometheus datasource → auto-loads the 4 dashboard JSONs. Zero clicks.

## 3. Every configuration file — path, mount point, what it does

### Where the repo files land inside the containers

| Repo file | Inside container | Mode |
|---|---|---|
| `monitoring/prometheus/prometheus.yml` | `/etc/prometheus/prometheus.yml` | read-only |
| `monitoring/prometheus/alerts.yml` | `/etc/prometheus/alerts.yml` | read-only |
| `monitoring/alertmanager/alertmanager.yml` | `/etc/alertmanager/alertmanager.yml` | read-only |
| `monitoring/grafana/provisioning/` (whole tree) | `/etc/grafana/provisioning/` | read-only |

Because mounts are read-only **at container start**, every edit needs a restart:
```bash
docker compose restart prometheus     # after prometheus.yml / alerts.yml edits
docker compose restart alertmanager   # after alertmanager.yml edits
docker compose restart grafana        # after provisioning / dashboard JSON edits
```
(or, since `--web.enable-lifecycle` is set: `curl -X POST http://localhost:9090/-/reload`)

### 3.1 `monitoring/prometheus/prometheus.yml` — what to scrape

```yaml
global:
  scrape_interval: 15s      # collect from every target every 15s
  evaluation_interval: 15s  # evaluate alert rules every 15s

alerting:                   # where FIRED alerts are pushed
  alertmanagers:
    - static_configs:
        - targets: ['alertmanager:9093']

rule_files:
  - 'alerts.yml'            # mounted next to this file

scrape_configs:             # the 7 jobs
  - job_name: 'prometheus'    # self-monitoring
    static_configs: [{ targets: ['localhost:9090'] }]
  - job_name: 'node-exporter' # host/OS
    static_configs: [{ targets: ['node-exporter:9100'] }]
  - job_name: 'backend'       # the Node.js API's own /metrics
    metrics_path: '/metrics'
    static_configs: [{ targets: ['backend:3000'] }]
  - job_name: 'nginx'         # web server, via nginx-exporter
    static_configs: [{ targets: ['nginx-exporter:9113'] }]
  - job_name: 'mongodb'
    static_configs: [{ targets: ['mongodb-exporter:9216'] }]
  - job_name: 'cadvisor'      # containers
    static_configs: [{ targets: ['cadvisor:8080'] }]
  - job_name: 'manar-app-backend'   # ⚠️ leftover — not deployed, always DOWN
```

What each piece does:

- **`global`** — the heartbeat: every 15 seconds, hit every target below.
- **`alerting`** — the push side: when an alert FIRES, POST it to Alertmanager.
- **`rule_files`** — alerts live in a separate file so you can edit them
  without touching the scrape config.
- **`scrape_configs`** — targets are **compose service names**: Prometheus
  resolves them through Docker's internal DNS on the shared network.
- The `manar-app-backend` job references a service that isn't in this compose —
  Prometheus shows it permanently DOWN in `/targets`. Cosmetic leftover.

### 3.2 `monitoring/prometheus/alerts.yml` — when to alert (26 alerts, 4 groups)

Anatomy of one rule, explained line by line:

```yaml
- alert: HighCPUUsage
  expr: 100 - (avg by(instance) (rate(node_cpu_seconds_total{mode="idle"}[5m])) * 100) > 80
  for: 5m
  labels:
    severity: warning
  annotations:
    summary: "High CPU usage on {{ $labels.instance }}"
    description: "CPU usage is above 80% for 5 minutes (current: {{ $value | printf \"%.1f\" }}%)"
```

- `node_cpu_seconds_total{mode="idle"}` — a **counter** of idle CPU-seconds the
  kernel has spent (exposed by node-exporter).
- `rate(...[5m])` — per-second growth of that counter over the last 5 minutes.
- `avg by(instance)` — average across all cores of that machine.
- `* 100` → percent; `100 - ...` flips idle% into **used%**.
- `> 80` — the condition. **`for: 5m`** — it must stay TRUE continuously for
  5 minutes; before that the alert is "pending", not fired.
- `labels.severity` — drives Alertmanager routing (critical escalates).
- `annotations` — `{{ $labels.* }}` and `{{ $value }}` are filled in at fire time.

The 26 rules at a glance:

| Group | Alert | Condition (`expr` essence) | for | Sev |
|---|---|---|---|---|
| `vm_alerts` (node-exporter) | HighCPUUsage | used CPU > 80% | 5m | warning |
| | CriticalCPUUsage | used CPU > 95% | 2m | critical |
| | HighMemoryUsage | (total−available)/total > 85% | 5m | warning |
| | CriticalMemoryUsage | same > 95% | 2m | critical |
| | DiskSpaceLow | any non-tmpfs fs > 85% | 5m | critical |
| | DiskWillFillIn24Hours | `predict_linear(avail[6h], 24h) < 0` — **forecast** | 30m | warning |
| | HighNetworkTraffic | receive > 100 MB/s (excl. lo) | 5m | warning |
| | HighDiskIOUtilization | disk busy time > 90% | 5m | warning |
| | HighLoadAverage | load15 per core > 2 | 10m | warning |
| | HighSwapUsage | swap > 80% | 5m | warning |
| | SystemdServiceFailed | any unit `state="failed"` | 1m | warning |
| `app_alerts` | BackendDown | `up{job="backend"} == 0` | 1m | critical |
| | NginxDown | `up{job="nginx"} == 0` | 1m | critical |
| | MongoDBDown | `up{job="mongodb"} == 0` | 1m | critical |
| | HighResponseTime | p95 latency > 2s | 5m | warning |
| | HighErrorRate | 5xx > 5% of requests | 5m | critical |
| | High4xxRate | 4xx > 25% of requests | 10m | warning |
| | NoTraffic | zero requests for 10m | 15m | warning |
| | HighActiveConnections | > 500 concurrent | 2m | warning |
| `container_alerts` (cAdvisor, `name=~"devopsacademy.*"`) | ContainerHighCPU | > 80% | 5m | warning |
| | ContainerHighMemory | > 85% of its limit | 5m | warning |
| | ContainerRestarting | > 3 restarts / 15m (**crash loop**) | 1m | critical |
| | ContainerKilled | not seen for > 60s | 1m | critical |
| `mongodb_alerts` | MongoDBHighConnections | > 100 current conns | 5m | warning |
| | MongoDBSlowQueries | > 1000 queries/s | 5m | warning |
| | MongoDBReplicationLag | secondary > 10s behind | 2m | critical |

Note the `up` metric: Prometheus **generates it automatically** per scrape job —
`1` when the scrape succeeded, `0` when it failed. It powers both the
`*Down` alerts and the "Backend Status" stat panels in Grafana.

### 3.3 `monitoring/alertmanager/alertmanager.yml` — what happens after firing

```yaml
route:
  group_by: ['alertname', 'severity']
  group_wait: 30s          # batch related alerts into one notification
  group_interval: 5m       # new alerts in a group → new notification
  repeat_interval: 4h      # re-notify unresolved alerts every 4h
  receiver: 'default'
  routes:
    - match: { severity: critical }
      receiver: 'critical'
      repeat_interval: 1h  # critical escalates: re-notify hourly

receivers:
  - name: 'default'        # webhook_configs: []  ⚠️
  - name: 'critical'       # webhook_configs: []  ⚠️

inhibit_rules:             # critical fires → matching warning silenced
  - source_match: { severity: 'critical' }
    target_match:  { severity: 'warning' }
    equal: ['alertname', 'instance']
```

- Alertmanager **never evaluates anything** — it only handles what Prometheus
  already decided to fire.
- **Grouping** — e.g. 6 node alerts of the same name/severity arrive as ONE
  notification after the 30s `group_wait`.
- **Inhibition** — `CriticalCPUUsage` firing mutes `HighCPUUsage` for the same
  instance: no duplicate noise.
- ⚠️ **Both receivers are empty placeholders** (`webhook_configs: []`) — fired
  alerts show up in the Alertmanager UI (`:9093`) but nothing is sent anywhere.
  Add a Slack/email/webhook receiver here to actually get paged.

### 3.4 `monitoring/grafana/provisioning/` — zero-click Grafana setup

`datasources/datasource.yml` — auto-registers Prometheus on every boot:

```yaml
datasources:
  - name: Prometheus
    type: prometheus
    access: proxy                  # Grafana queries server-side (compose net)
    url: http://prometheus:9090    # compose service name
    isDefault: true                # dashboards use it without naming it
    editable: true
```

`dashboards/dashboards.yml` — a **file provider** that loads every dashboard
JSON in `dashboards/json/` on every boot:

```yaml
providers:
  - name: 'DevOps Academy'
    folder: ''                 # → General folder
    type: file
    options:
      path: /etc/grafana/provisioning/dashboards/json
```

### 3.5 The 4 dashboard JSONs (in `monitoring/grafana/provisioning/dashboards/json/`)

| File | Title (uid) | Panels | Content |
|---|---|---|---|
| `vm-system-dashboard.json` | DevOps Academy - VM System Metrics (`devopsacademy-vm-system`) | 26 | Rows: **System Overview** (CPU/Mem/Disk/Swap gauges, Uptime, Load) · **CPU Details** · **Memory Details** · **Disk & Storage** (bar-gauge, I/O, IOPS, latency) · **Network** (traffic, packets, errors/drops, TCP) · **File Descriptors & Processes** |
| `app-business-dashboard.json` | DevOps Academy - Application & Business (`devopsacademy-app-business`) | 34 | Service status stats, req/s, error rate, requests by status/route, latency p50/p95/p99 (+ by route), request/response size, errors by type · **business metrics**: enrollments (total/approved/pending), active courses, site visits (total/today) · MongoDB connections/ops/network · per-container CPU/mem/net/disk · Node.js process metrics, event-loop lag, handles |
| `devopsacademy-dashboard.json` | DevOps Academy - Infrastructure & App | 11 | Compact overview: gauges, service status, req/s, p95, network, Mongo connections |
| `manarapp-dashboard.json` | Manar App Dashboard | 9 | ⚠️ Leftover from another app — its backend isn't deployed, panels stay empty |

## 4. The exporters — who actually produces the metrics

### 4.1 node-exporter — the host machine

Mounts the host's `/proc`, `/sys`, `/` **read-only** and points its collectors
at them — so it reports **host** metrics, not its own container:

```yaml
volumes: [/proc:/host/proc:ro, /sys:/host/sys:ro, /:/rootfs:ro]
command:
  - --path.procfs=/host/proc
  - --path.sysfs=/host/sys
  - --path.rootfs=/rootfs
  - --collector.filesystem.mount-points-exclude=^/(sys|proc|dev|host|etc)($$|/)
```

Exposes ~1000 series at `node-exporter:9100/metrics`: `node_cpu_seconds_total`,
`node_memory_*`, `node_filesystem_*`, `node_network_*`, `node_load15`,
`node_systemd_unit_state`… Source of the whole `vm_alerts` group and the
VM System dashboard.

### 4.2 cAdvisor — every container on the host

`privileged: true` + mounts `/`, `/var/run` (Docker socket), `/sys`,
`/var/lib/docker`, `/dev/disk` — it auto-discovers **all** containers and
reports per-container CPU, memory, network, disk, **restart counts** and
last-seen timestamps at `cadvisor:8080/metrics`. Container alerts filter with
`{name=~"devopsacademy.*"}` so other containers on the host don't trip them.

### 4.3 mongodb-exporter — the database

```yaml
image: percona/mongodb_exporter:0.40
environment: [MONGODB_URI=mongodb://mongo:27017]
command: [--mongodb.uri=mongodb://mongo:27017, --collect-all]
```

Connects to Mongo as a client, runs server-status commands, exposes
`mongodb_ss_connections`, `mongodb_ss_opcounters_*`, replset stats…
`--collect-all` enables every collector.

### 4.4 nginx-exporter — the web server (and the nginx.conf ACL)

nginx itself exposes a tiny counters page, `stub_status`. In `nginx/nginx.conf`:

```nginx
location /nginx_status {
    stub_status;
    allow 172.0.0.0/8;    # Docker bridge networks — where the exporter lives
    allow 192.168.0.0/16;
    allow 10.0.0.0/8;
    deny all;             # everyone else gets 403
}
```

The exporter is told to fetch exactly that:

```yaml
command: ['-nginx.scrape-uri=http://web:80/nginx_status']
```

It translates the stub_status text (Active connections / accepts / handled /
requests) into `nginx_*/nginxprometheus_*` series at `nginx-exporter:9113`.
The ACL matters: without it, anyone on the internet could read the counters.

### 4.5 The backend — the app is its own exporter (prom-client)

`backend/server.js` uses `prom-client` (in `package.json`). Two parts:

**① Built-in process metrics** — one line:
```js
collectDefaultMetrics({ prefix: 'devopsacademy_' });
```
→ Node.js event-loop lag, heap/GC, active handles, etc. (the
"Node.js Process Metrics" / "Event Loop Lag" panels).

**② Custom metrics, defined in code:**

| Metric | Type | Labels | Meaning |
|---|---|---|---|
| `http_requests_total` | Counter | method, route, status | every HTTP request |
| `http_request_duration_seconds` | Histogram (0.01–5s buckets) | method, route, status | latency → powers p50/p95/p99 |
| `http_active_connections` | Gauge | — | in-flight requests right now |
| `devopsacademy_enrollments_total` | Gauge | status | business: enrollments |
| `devopsacademy_enrollments_by_course` | Gauge | course, status | per-course |
| `devopsacademy_courses_active` | Gauge | — | active courses |
| `devopsacademy_visits_total` / `_today` | Gauge | — | site visits |
| `devopsacademy_service_requests_total` | Gauge | status | service-page requests |
| `devopsacademy_db_operation_duration_seconds` | Histogram | operation, collection | Mongo op latency |
| `http_request_size_bytes` / `http_response_size_bytes` | Histogram | method(, route) | payload sizes |
| `devopsacademy_errors_total` | Counter | type, route | server_error / client_error |

**③ The middleware** instruments every request automatically:

```js
app.use((req, res, next) => {
  if (req.path === '/metrics') return next();   // don't meter the meter
  activeConnections.inc();                      // gauge up
  const start = Date.now();
  res.on('finish', () => {                      // when the response is sent:
    activeConnections.dec();
    const duration = (Date.now() - start) / 1000;
    httpRequestsTotal.inc({ method, route, status: res.statusCode });
    httpRequestDuration.observe({ method, route, status }, duration);
    if (res.statusCode >= 500)      errorRate.inc({ type: 'server_error', route });
    else if (res.statusCode >= 400) errorRate.inc({ type: 'client_error', route });
  });
  next();
});
```

**④ The endpoint** Prometheus scrapes:
```js
app.get('/metrics', async (req, res) => {
  res.set('Content-Type', promClient.register.contentType);
  res.end(await promClient.register.metrics());   // plain-text exposition
});
```

So the "backend" scrape job isn't going through any intermediary — the Node.js
process itself answers `GET /metrics` with all of the above.

## 5. The journey of one metric (step by step)

Follow the CPU gauge, end to end:

1. **Produce** — node-exporter reads the kernel's CPU counters from the mounted
   `/host/proc` and serves them as text at `http://node-exporter:9100/metrics`:
   ```
   node_cpu_seconds_total{cpu="0",mode="idle"} 123456.78
   ```
2. **Pull** — every 15s (the `scrape_interval`), Prometheus GETs that URL
   (job `node-exporter` from `prometheus.yml`).
3. **Store** — each value is written to the TSDB with a timestamp, into the
   `prometheus_data` volume, kept 30 days (`--storage.tsdb.retention.time=30d`).
4. **Evaluate** — every 15s Prometheus also evaluates every `expr` in
   `alerts.yml`. If `HighCPUUsage`'s expression stays TRUE for `for: 5m`, the
   alert goes pending → firing.
5. **Push** — fired alerts are POSTed to `alertmanager:9093/api/v2/alerts`,
   grouped by `alertname`+`severity`, routed (critical → 1h repeat), inhibited.
6. **Query** — when you open a Grafana panel, Grafana (from its container, via
   `access: proxy`) sends the panel's PromQL to `http://prometheus:9090/api/v1/query`.
   Prometheus computes `100 - (avg(rate(node_cpu_seconds_total{mode="idle"}[5m]))*100)`
   **on the fly** from the stored samples and returns JSON.
7. **Draw** — Grafana renders the gauge/timeseries. Nothing is pre-aggregated —
   every pixel is a query against raw stored samples.

Handy equivalents you can run yourself:
```bash
# see what Prometheus sees
curl -s http://localhost:9090/api/v1/query --data-urlencode \
  'query=100 - (avg(rate(node_cpu_seconds_total{mode="idle"}[5m]))*100)'

# see raw exporter output
curl -s http://localhost:8081/metrics | grep node_cpu   # cAdvisor UI → metrics link
docker compose exec web curl -s http://backend:3000/metrics | head
```

## 6. How the dashboards were made (UI → JSON → provisioning)

The dashboards in `dashboards/json/` follow this exact pipeline:

1. **Build in the Grafana UI** — new dashboard → **Add panel** → pick the
   visualization (**Gauge**, **Stat**, **Time series**, **Bar gauge**) → write
   the PromQL query → set unit/thresholds/legend → group panels under
   collapsible **Row** panels (that's the "System Overview / CPU Details / …"
   sections in the VM dashboard).
2. **Export as JSON** — panel menu → **Share → Export → Save as JSON**, or
   dashboard → JSON model. This captures queries, thresholds, colors, layout.
3. **Commit the JSON** into
   `monitoring/grafana/provisioning/dashboards/json/` — it becomes part of the
   repo and lands on the server with the next deploy.
4. **Provisioning picks it up** — `dashboards.yml`'s file provider loads every
   JSON in that folder **on every Grafana start**. No manual import, ever.

Real examples from your dashboards:

| Panel | Type | PromQL (exactly as in the JSON) |
|---|---|---|
| CPU Usage (VM) | Gauge | `100 - (avg(rate(node_cpu_seconds_total{mode="idle"}[5m])) * 100)` |
| Disk Usage / | Gauge | `(1 - (node_filesystem_avail_bytes{mountpoint="/",fstype!="tmpfs"} / node_filesystem_size_bytes{...})) * 100` |
| Uptime | Stat | `time() - node_boot_time_seconds` |
| Backend Status | Stat (color by value) | `up{job="backend"}` |
| Requests/sec | Stat | `sum(rate(http_requests_total[5m]))` |
| Response Time p50/p95/p99 | Time series | `histogram_quantile(0.95, sum(rate(http_request_duration_seconds_bucket[5m])) by (le))` |
| Total Enrollments | Stat | `sum(devopsacademy_enrollments_total)` |

Reading the p95 query: `http_request_duration_seconds_bucket` = cumulative
latency buckets (from the Histogram) → `sum by (le)` across routes →
`histogram_quantile(0.95, ...)` interpolates the 95th percentile from bucket
boundaries. Same expression powers the `HighResponseTime` alert.

⚠️ **The JSON is the source of truth.** Because dashboards are file-provisioned,
edits made only in the UI are reverted at the next Grafana restart. The flow
for changes: edit in UI → re-export JSON → overwrite the file in the repo →
`docker compose restart grafana` (or let the next deploy do it).

## 7. Running it / verifying / everyday commands

```bash
# everything (app + monitoring) — monitoring needs no build, images are pulled
docker compose up -d

# just the monitoring stack (8 services)
docker compose up -d prometheus grafana node-exporter cadvisor \
                    mongodb-exporter nginx-exporter alertmanager

# are all scrape targets UP? (the authoritative health view)
#   local:  http://localhost:9090/targets
#   server: ssh -L 9090:localhost:9090 ubuntu@<EIP>  → same URL
docker compose exec web curl -s http://prometheus:9090/api/v1/targets \
  | grep -o '"health":"[a-z]*"' | sort | uniq -c     # expect: "health":"up" ×7

# change a config → restart the owning container
vim monitoring/prometheus/alerts.yml  && docker compose restart prometheus
vim monitoring/alertmanager/alertmanager.yml && docker compose restart alertmanager
# prometheus only (no restart): curl -X POST http://localhost:9090/-/reload

# add/modify a dashboard → export JSON → commit → restart grafana
docker compose restart grafana

# where data lives / how much time-series history
docker volume ls | grep -E "prometheus_data|grafana_data"   # 30d retention
```

## 8. Accessing it — local PC vs server

| Service | On your PC (compose up) | On the server |
|---|---|---|
| Grafana | `http://localhost:3001` | `https://devopsacademy.cloud-stacks.com/grafana/` (Cloudflare → nginx `^~ /grafana/` → `grafana:3000`) |
| Prometheus | `http://localhost:9090` | loopback only — SSH tunnel `ssh -L 9090:localhost:9090 ubuntu@<EIP>` |
| Alertmanager | `http://localhost:9093` | loopback only — same tunnel trick (`-L 9093:localhost:9093`) |
| cAdvisor UI | `http://localhost:8081` | loopback only |
| Login | `GRAFANA_USER` / `GRAFANA_PASS` from `.env` | same (rendered by Ansible into the server `.env`) |

## 9. Known notes / gotchas

1. **Alerts go nowhere (yet)** — Alertmanager receivers are empty
   `webhook_configs: []`. Alerts fire, appear in the UI, but nothing is sent.
2. **`manar-app-backend` leftovers** — its scrape job + dashboard reference a
   service that isn't deployed: permanently DOWN in `/targets`, empty panels.
   Remove both, or ignore.
3. **Config edits need a restart** — every config is bind-mounted read-only at
   container start (commands in §3/§7).
4. **UI edits are not persistent for provisioned dashboards** — the JSON files
   win on every restart; re-export after UI changes.
5. **30-day retention** — older samples are dropped by Prometheus itself
   (`--storage.tsdb.retention.time=30d`); `prometheus_data` grows to a stable
   size, it doesn't grow forever.
