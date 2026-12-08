# R07 Curator resilience — draft review candidate

Related: #6. R05 baseline 7585401740397571773bef9a16ac93dd40388a2e.
Evidence fixture: 50feebe46e8757c85e51d2b09baaaf66782fbc43 (operator-sanitized; never deploy or package fixture).
No router installation is authorized by this draft.

## Incident diagnosis

The actual worker starts emergency scanning without checking whether the managed group is in the running route. apply_pool stages and commits the pool, calls stock restart, waits 15 seconds, looks for a group in ANY generated ACL JSON (including stale files), then checks YouTube. On failure it calls recover and restarts again. emergency_fast_first can attempt more than one mutation per scan. The stock restart can return success when the service lock is busy. The worker does not check process identity, or verify exact members on rollback. This explains the repeat loop after manual bypass; it does not prove which call failed on 07 Dec.

The archived journal was created at 21:55:32 local on 07 Dec and the archive filename implies 22:19:56 (24m24s later, before the next day's power failure). Its version-1 fields are before/after hashes and snapshots, not transaction phases. It changes fallback and removes two members. No contemporaneous worker/service logs or actual restart PID survive. The tx CLI delegates to require("vless_curator_tx"); this Lua implementation was not supplied. Its recovery/archive semantics and the exact cause of the earlier incomplete transaction cannot yet be established. Request the module (resolve package.path locally) and any unit tests. Do not equate archive with successful restore.

The current shunt fixture explicitly routes YouTube via a separate node; the managed URLTest is used by other rules. YouTube 204 is only a general traffic safety check in that topology, not proof of pool health. R07 suppresses health-driven pool recovery unless routing the check via the group can be proven; ordinary policy/speed maintenance remains available in ACTIVE. Do not silently relax validation.

## Candidate design and limits

- ACTIVE requires matching UCI topology and route references in the default ACL JSON path referenced by a uniquely identified xvcore process; reject files newer than procfs process-directory mtime. The target must verify procfs timestamp behavior; a matching path does not independently prove loaded bytes. STANDBY is confirmed bypass; WAIT_READY includes inconsistent/unsupported topology, missing process/config, pending UCI deltas or unresolved journal. Xray and alternate ACL paths are deliberately unsupported by this candidate (safe defer).
- Gate scheduler, health, emergency, manual worker, probes and apply; compare config and JSON digest plus PID/start time before scan and under Curator lock before staging/apply. Manual writers do not necessarily share Curator lock; native tx CAS and final validation are still required. Do not claim atomicity against arbitrary concurrent writers.
- A persistent breaker reserves a mutation before prepare, up to 2, and survives daemon restart. Cooldown is at least 1800s; expiry alone never rearms. Automatic recovery requires an observed managed-route outage followed by verified managed-route recovery; if unprovable, an explicit controlled rearm is required. Successful committed transactions clear the consecutive failure budget. Missing/corrupt state fails closed. No UCI writes in standby/wait.
- Separate boot recovery with one automatic attempt per journal and no automatic restart/restore for ambiguous transactions created in the current boot; ambiguous restarts retain the journal. Ordinary scheduler/worker does not automatically roll back pending transactions. Restore requires matching before/after hash and active topology; exact pool verification and changed core identity required before clearing. A timeout does not prove descendants stopped; no automatic second restart after ambiguous outcome. Record separate phase evidence, without changing hidden tx library format.
- Full crash-recovery acceptance remains blocked on the actual Lua transaction library, target service behavior, and reviewer verification of timing/locking. Do not install this draft as production.

## Offline review procedure

Use a protected offline root containing exact original accepted worker and init script, not the live root. Run python3 scripts/patch-curator-r07.py OFFLINE_ROOT. The worker pin is the accepted 01 Dec live SHA, not the sanitized SHA; if different, stop and reconcile. Review all four files; shell helper and Lua topology helper are new. No real code or JSON from the evidence branch is embedded in the deliverable.

Before first approved installation only, initialize the missing persistent state with a protected, no-clobber creation of /etc/vless-node-curator/r07-breaker containing "v1 0 0 0" (0600 root:root). Never overwrite an existing breaker on update/reset. Missing state thereafter fails closed. Explicit rearm: vless-node-curator rearm confirm, under main lock, active topology, no pending journal, after cooldown. Manual recovery requires vless-node-curator recover confirm after review; never remove a journal or lock to force progress.

Installation and live tests remain the independent operator's responsibility after approval. Verify exact hashes, ash/Lua syntax, no restarts/UCI changes in direct mode over multiple light checks, return to shunt, active maintenance, failure budget across process restarts, bounded restart and recovery, TV and resource floors. Back up worker/init/new files and state, preserve pending journal and phase evidence. R05 rotation tests remain mandatory. No change to R06 firewall branch.
