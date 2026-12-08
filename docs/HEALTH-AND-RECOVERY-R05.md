# Health, monitoring and recovery — R05

This document collects read-only health checks, normal log behavior, Curator reset semantics and first-line recovery for the live R05 target.

## 1. Routine read-only health snapshot

Run these checks without changing UCI, restarting services or deleting state:

```sh
date
pidof xvcore
pidof vless-node-curator
grep '^MemAvailable:' /proc/meminfo
free
df -k /overlay
tail -n 100 /tmp/vless-node-curator.log
tail -n 100 /tmp/log/passwall2.log
```

Expected:

- exactly one production `xvcore` process;
- the Curator worker is running when its schedule is active;
- `MemAvailable` is at least 40 MiB;
- `/overlay` has at least 10 MiB free;
- logs show normal measurement, traffic deferral or known benign messages, not an unexplained restart/rollback loop.

A silent Curator interval is not automatically a failure: it may be waiting for its schedule, a lock, resources or traffic to become idle.

## 2. File integrity snapshot

Run `sha256sum` against the six rotation files and the other critical paths:

```sh
sha256sum \
  /usr/share/passwall2/subscribe.lua \
  /etc/init.d/passwall2 \
  /usr/libexec/vless-node-curator \
  /usr/lib/lua/luci/passwall2/xvcore_rotation.lua \
  /usr/libexec/xvcore-refresh-rotation \
  /usr/libexec/xvcore-verify-rotation-pool \
  /usr/bin/xvcore \
  /usr/libexec/vless-node-curator-reset \
  /usr/libexec/vless-node-curator-current-node \
  /usr/lib/lua/luci/controller/vless_node_curator.lua \
  /usr/share/passwall2/app.sh
```

Compare the complete 64-character values with [deployment/r05-runtime-inventory.lock](../deployment/r05-runtime-inventory.lock). The inventory contains the full live SHA-256 values captured 2026-12-01 at approximately 01:10. These identify the accepted bytes on the router at that time; they do not by themselves prove source provenance or package ownership.

The four additional Curator components are also hashed in the inventory: `vless-node-curator-policy`, `vless-node-curator-speed-policy`, `vless-node-curator-tx` and `vless-node-curator-vless-activity`. Their exact installed paths were not included in the handoff; resolve them from the package manifest before adding them to a path-based command or package update.

Also check:

- owner is `root:root`;
- shell executables and init script have mode `0755`;
- Lua source/module files have mode `0644`;
- the four additional Curator components match the recorded hashes at their actual installed paths;
- `xray-core 26.11.9-r1` remains an installed but inactive package; PassWall 2 uses `/usr/bin/xvcore`.

The critical runtime file hashes are now captured. Package-level inventory remains partial until the exact package/IPK hashes, ownership and complete package file manifests are recorded.

## 3. UCI, transaction and lock health

The rotation helper refuses to start when it sees a pending Curator transaction or unsaved UCI deltas in the relevant packages. The known pending transaction marker is:

```text
/etc/vless-node-curator/tx-pending
```

The helper also checks pending UCI changes and rpcd UCI delta files for `passwall2`, `xvcore` and `vless-node-curator`.

Useful read-only checks:

```sh
test ! -e /etc/vless-node-curator/tx-pending
uci -q changes passwall2
uci -q changes xvcore
uci -q changes vless-node-curator
```

Each `uci changes` command should produce no pending changes. Check the process list for active subscription, Curator, probe or apply processes before a maintenance operation.

Known flock paths used by the R05 refresh helper:

- `/var/run/vless-node-curator-reset.flock`;
- `/var/run/vless-node-curator.flock`.

A flock file may remain on disk when no process holds the lock. **File existence is not proof that the lock is held.** Do not remove lock files. Let the owning command acquire/release locks normally and inspect running processes when diagnosing contention. The stock PassWall subscription lock must also remain in place; do not bypass or unlink it.

For subscription metadata, inspect the MD5 for the actual configured source section locally:

```sh
uci -q get passwall2.<subscription-section>.md5
```

Replace the placeholder locally. Do not publish the real section name or subscription metadata.

## 4. RAM and flash monitoring

The R05 read-only sampler is:

```sh
sh scripts/ram-sampler.sh 1800 0.5 > /tmp/xvcore-memory.tsv
```

It samples system memory and selected process RSS/HWM/PSS without printing command lines or endpoints. The script supports a maximum duration of 1800 seconds and intervals of 0.25, 0.5, 1 or 2 seconds.

Interpretation:

- below 50 MiB MemAvailable: early warning / stop or defer memory-intensive testing;
- below 40 MiB: hard acceptance failure; the sampler exits nonzero;
- below 10 MiB free overlay: hard flash-reserve failure;
- the sampler is read-only and does not kill processes. The operator must supervise and stop the test at the early-warning threshold.

The R05 rotation helper itself requires at least 50 MiB MemAvailable and 10 MiB free overlay at preflight and throughout the managed probe. A rotation may therefore defer even when the general 40 MiB floor has not been breached.

The operator reported approximately 94 MiB MemAvailable during the accepted TV YouTube stream. A core RSS range of 30–35 MiB was reported as an expected observation for the accepted setup; it is not a universal SLA. Use simultaneous MemAvailable, RSS/HWM/PSS, flash and workload measurements rather than comparing a single RSS number.

## 5. Normal and benign log behavior

| Message / behavior | Interpretation |
|---|---|
| Curator traffic-active deferral, return code 77 | Normal. Curator deliberately postpones measurement while traffic is active. |
| Xray Load Balancing `Unable to find a new node` | Benign for unmanaged Xray groups that are outside the Curator-managed sing-box URLTest pool. Investigate only if it affects the managed pool or actual traffic. |
| xvcore PID changes during a Curator pool transaction | Expected when the managed pool is applied and PassWall restarts the core. Confirm that exactly one new process remains and the pool verifies. |
| `daemon.err` `can't open /proc/<pid>/cmdline: No such file` around worker line 79 | Known cosmetic process-inspection race: the process exited between enumeration and cmdline read. It is not by itself evidence of a failed probe. |
| `SPEED_DEGRADED` for a previously accepted seed | Expected signal that a node fell below the speed threshold; the emergency pool logic can switch after its one-confirmation degraded-node path. |
| `staged rotation seed verified` | Expected success signal during the accepted managed refresh path. |
| `Failed or timed out` during an acceptance refresh | Treat as a failed test until the cause is understood; do not declare acceptance from a partial log. |
| `refresh rollback failed; manual recovery required` | Critical. Preserve the evidence directory and recover using the protected backup; do not rerun or overwrite the live config blindly. |

Normal candidate admission requires two consecutive successful measurements (`confirm_runs`). After a deliberate full measurement reset, the pool may need one or two normal cycles to rebuild. The emergency degraded-node switch is a separate safety path and must not be confused with ordinary candidate admission.

## 6. Curator measurement reset

Use only the installed reset utility:

```sh
/usr/libexec/vless-node-curator-reset
```

The accepted reset behavior, confirmed by code review and a live reset at approximately 00:13 on 2026-12-01:

**Clears**
- `state.tsv`;
- `last_run`;
- `fallback-last`;
- `last_scope`;
- `needs-confirm`;
- PIDFILE;
- `phase`;
- the Curator log at `/tmp/vless-node-curator.log`.

**Preserves**
- `pool-status.tsv` (confirmed present immediately after reset and subsequently updated by Curator);
- Curator configuration;
- the active PassWall pool;
- emergency hold.

The utility refuses to reset while there are unsaved UCI changes or an unfinished transaction. Check:

```sh
cat /tmp/vless-node-curator-reset.status
```

`pool-status.tsv` is deliberately preserved. Do not manually delete it or add it to a reset procedure.

Never manually remove `state.tsv`, `last_run`, `fallback-last`, `last_scope`, `needs-confirm`, PIDFILE, `phase`, `pool-status.tsv`, transaction markers or lock files. A reset is an explicit measurement-history operation, not a routine repair for every Curator issue.

## 7. First-line troubleshooting

### Curator is quiet

1. Check whether traffic-active deferral is expected.
2. Check the worker process and recent log timestamps.
3. Check pending transaction marker and UCI changes.
4. Check MemAvailable and overlay free space.
5. Check whether a legitimate operation owns a Curator/reset/subscription lock.
6. Do not delete locks or state to force a cycle.

### Pool did not change after a refresh

1. Confirm the subscription command returned zero.
2. Confirm `staged rotation seed verified` was logged.
3. Run the integrated rotation-context/verify path.
4. Run the Lua pool verifier against the active runtime JSON and configured pool section.
5. Check the actual `urltest_node` membership and subscription MD5 locally.
6. Confirm the normal Curator cycle resumes. A successful seed does not mean every candidate has already been measured and admitted.

### Refresh retained evidence or reports manual recovery

1. Stop other configuration writers.
2. Preserve the entire `/tmp/xvcore-refresh.*` directory and relevant logs.
3. Inspect the reported phase: staged, apply-started, apply-complete, restored or rollback failure.
4. Compare the live `/etc/config/passwall2` with the saved pre-apply baseline before restoring anything.
5. If the helper reports external edit or manual recovery, do not overwrite that edit blindly. Use the protected pre-operation backup and verify the complete original service state.
6. After recovery, verify pool, YouTube 204, TV, Curator and resource thresholds.

### xvcore PID changed

A PID change is normal during a managed pool transaction. Confirm the new process uses `/usr/bin/xvcore`, exactly one production core remains, the active runtime JSON passes the pool verifier and YouTube traffic works. Repeated PID changes without corresponding transactions or a stable final process require investigation.

### Shunt-only DNS failure (2026-12-08, issue #7)

If a direct node works but a shunt-routed service immediately returns NXDOMAIN, do not assume the managed pool or core is broken. The operator reported 619 inherited domain-specific dnsmasq server directives pointing at an external plaintext DNS resolver. PassWall copied these directives into its own instances, while dnsmasq traffic was exempt from proxy routing. The resulting direct DNS path produced suspicious negative responses, even for nonexistent names. The interception source and the origin of the directives are unknown.

Inspect locally, without publishing private configuration or query history:

```sh
# Count per-domain server directives in UCI (do not print the domain list).
uci -q show dhcp | awk '/^dhcp\..*\.server=/ {for(i=1;i<=NF;i++) if($i ~ /\//) n++} END {print n+0}'
# List generated dnsmasq configuration file names only.
ls -l /var/etc/dnsmasq.conf.* 2>/dev/null
# Count directives per generated file without printing domains.
for f in /var/etc/dnsmasq.conf.*; do
  [ -f "$f" ] || continue
  printf '%s: ' "$f"
  grep -c '^server=/' "$f" || :
done
```

These counts are indicators only; inspect the actual resolver destinations and include files privately and correlate them with the effective shunt policy. Compare the direct and shunt DNS paths, query response latency/authority section, and actual egress. A fast NXDOMAIN with no tunnel connection is a diagnostic clue, not proof of the identity of an interceptor.

The live mitigation removed the conflicting 619 entries after a protected backup. The operator confirmed TV playback and the working path dnsmasq -> 127.0.0.1:2002 -> xvcore DNS routing -> tunnel for proxied domains. The mitigation is persistent UCI configuration; its survival against an unknown producer of those entries is not yet established. Inspect cron, init scripts and package/configuration management for reintroduction. Do not blanket-delete custom DNS overrides: preserve LAN/split DNS, bootstrap resolvers and intentional direct-domain settings. Any change requires a backup, reviewed scope and target verification after restart/reboot.

See [issue #7](https://github.com/eliassmail-dotcom/xvcore-openwrt/issues/7) for the durable DNS-path fix and tests. The operator also reported that setting UCI loglevel and logfile did not enable core logs in generated JSON; see [issue #8](https://github.com/eliassmail-dotcom/xvcore-openwrt/issues/8). Do not launch an extra core routinely on the memory-constrained router; diagnostic logging needs a separately reviewed bounded mechanism.

## 8. Recovery principles

- Restore files with metadata from the matching backup.
- Restore configuration only when no concurrent writer is active.
- Do not restore an old Curator state snapshot over a newer valid transaction.
- Do not manually clear transaction markers or lock files to bypass a recovery path.
- Keep failed-apply evidence until the root cause and final state are established.
- After any recovery, verify the live pool, subscription MD5, core process count, YouTube 204, TV playback, DNS/direct path, RAM and flash reserve.

See [MAINTENANCE-R05.md](MAINTENANCE-R05.md), [ROTATION-UPDATE-R05.md](ROTATION-UPDATE-R05.md) and [CURATOR-UPDATE-R05.md](CURATOR-UPDATE-R05.md) for component-specific procedures.
