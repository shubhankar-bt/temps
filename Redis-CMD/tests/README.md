# Validation

Run only in an isolated Linux test environment from Redis-CMD. Do not point tests at shared Redis, real application credentials or a real cluster.

- `python3 tests/check.py` uses PyYAML and a fake kubectl to exercise launcher arguments, dry run, install, region guards, manifest rendering and application settings. It checks Bash and POSIX shell syntax. It does not execute Windows CMD.
- `python3 tests/live.py UAT` requires Redis 7.4 server, redis-check-rdb, redis-cli on PATH, and NSS_WRAPPER_LIB set to the absolute path of libnss_wrapper.so. DEV and PROD arguments select local scenarios only. Use an isolated disposable host with unused loopback ports 6379, 26379, 16379 and 16380. Run serially. The harness redirects container paths into temporary folders and maps three simulated pod hostnames to separate loopback IPs. It runs real server processes and stops only the processes it starts. It never contacts Kubernetes.
- UAT and PROD build a synthetic snapshot with an expiring key, seed AOF, verify replication, test restricted commands, interrupt the primary and one Sentinel and check promotion and rejoin. DEV verifies the planned switch and test-key TTL.
- For the optional Spring test, set SPRING_TEST_CP to a Java classpath containing the Spring Boot 3.3.0 Redis starter runtime dependencies with Lettuce, SnakeYAML and their transitive dependencies. Use JDK 21. Run the UAT scenario. A single application context reads and writes before interruption and checks recovery with bounded retries after election. Do not supply other Spring configuration overrides.

The harness does not prove the target image works under your cluster's security policies, CSI storage, network isolation, worker rescheduling or real FinCore client configurations. Verify them before cutover.
