# Redis Sentinel for Kubernetes

**Linux jump server / PuTTY** — follow [guide.md](guide.md). **Windows CMD** — see [guide-windows.md](guide-windows.md). For recovery, access controls and production review see [OPERATIONS.md](OPERATIONS.md).

Use a fresh copy of this folder. The Linux launcher reads a private, per-region file. Set NS explicitly, use the correct namespace UID, and set TLS=off. This release uses unencrypted Redis TCP with passwords and no certificates. It never changes Kubernetes API trust settings.

Start with `bash ha.sh UAT check` after configuration. Only a maintenance-window restore should seed shared UAT or production. Do not scale the original standalone Deployment or change its Service selector. Credentials, configurations containing internal values and snapshots must stay outside Git.

See [tests](tests/README.md) for test coverage and limitations.
