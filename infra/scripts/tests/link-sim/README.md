# link-sim: a slow-link simulator for the copy-out rehearsal

Brief P5-S3 Section 10, corrections 35 and 38.1. Report:
`docs/checkpoints/p5-s3-c2.md`.

## Files

- `linksim.py`: the simulator. Python standard library only; no sudo, no `tc`.
- `copy-harness.sh`: runs `loadgen-run.sh`'s `fetch_run` on its own.
  - `old` is cut from tag `p5-s3-a-code`; `new` from the working tree.
  - It copies one run folder out of `experiment/loadgen-0` through
    `KUBECONFIG`, then compares sha256s with the source folder.
- `rehearse.sh`: one profile end to end, against a kind sandbox whose
  `kubectl proxy` is already listening:
  1. starts the simulator;
  2. runs `link-probe.sh`;
  3. copies with the old and the new code;
  4. stops the simulator by its pid.

## What it models

The path is:

```
kubectl (server http://127.0.0.1:SIM_PORT) -> linksim.py -> kubectl proxy -> API server
```

For every TCP connection, `linksim.py`:

- paces each direction to R KB/s (KB = 1000 B), in 1 KiB slices with no burst
  allowance;
- paces the sum of all connections to A KB/s, each direction;
- closes a connection 17 s after it opened if its first request asks for an
  HTTP upgrade (exec, cp, attach, port-forward), and never cuts a plain
  request;
- logs one line per connection: the first request's path, upgrade yes or no,
  bytes each way, seconds, and whether it was cut.

| Profile | R per connection | A total | Like |
|---|---|---|---|
| `21nov` | 6 KB/s | 24 KB/s | the 21 Nov copy-out |
| `slow` | 1.5 KB/s | 8 KB/s | about 4 times slower |
| `worst` | 0.75 KB/s | 4 KB/s | about 8 times slower |
| `open` | unpaced | unpaced | warm-up and copying in at full speed; no cut |

`--plain-unpaced` (diagnostic): only upgraded connections are paced and
counted, and plain requests go at full speed.

## What contradicts it (correction 38.1)

**Plain GETs.** Correction 35's spec throttles every connection, plain GETs
included. That contradicts the one measurement we have of the real link: on
21 Nov a plain GET of 1.6 MB ran at 195 KB/s beside exec streams of about
6 KB/s each.

Every `kubectl exec` first makes a plain GET of the pod (6.2 KB for the
sandbox's `loadgen-0`), so throttling it adds setup time to every exec. On
`worst` it took 11.2 s before the first byte, and the new copy-out failed:
a 4 KiB chunk needed 16.7 s against the 15 s timeout. With
`--plain-unpaced`, the time to the first byte was 2.5 s and the same copy-out
passed.

So the profile results overstate per-exec setup whenever the real link treats
plain GETs better than exec streams, as on 21 Nov. They can understate it only
if the link is uniformly slow, which the 23 Nov `/openapi/v2` reads (30 to
70 KB/s of payload) may suggest.

**Other gaps** (`p5-s3-c2.md` Section 8):

1. **The early close.** Through `kubectl proxy`, a websocket exec whose output
   backlogged was closed about 10.35 s after it started (`close 1006`). SPDY
   was not closed. `kubectl proxy` is not in the EKS path, so this may be a
   sandbox effect (correction 38.2).
2. **The 17 s cut** is modelled as a timer from connection open. The real
   mechanism is not known.
3. **Missing network effects.** No round-trip latency, no loss, and
   localhost socket buffers. The real link is to us-east-1, with 200 ms or
   more per round trip.
4. **Fixed R and A.** They are the same for every connection; the real
   sharing between streams is unknown.

## Use

```
python3 -I linksim.py --listen 18002 --upstream 127.0.0.1:18001 --profile slow --log sim.log
python3 -I linksim.py ... --rate 2 --total 8 --cut 0          # custom
python3 -I linksim.py ... --profile worst --plain-unpaced     # diagnostic
```

1. Run `kubectl proxy --port 18001 --reject-paths='^/fyp-reject-nothing$'`.
   The default `--reject-paths` refuses exec and attach.
2. Point a kubeconfig without credentials at `http://127.0.0.1:18002`.
3. Set `KUBECACHEDIR` to a scratch directory, so the discovery cache is not
   `~/.kube/cache`.

Stop the simulator and the proxy by their recorded pids, never by a pattern.
Never point it at EKS or `fyp`.
