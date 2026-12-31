# Changelog

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), the
versions follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

Everything since 1.2.0, the last stable release. See the upgrade notes in the README.

### Changed

- **Breaking:** paths moved from `/media/...` to `/application/...`, the container listens on 8080 and 8443 and runs as UID/GID 1001.
- **Breaking:** `linux/arm/v7` is no longer built.
- Alpine 3.25 with nginx 1.30, pinned by digest. acme.sh is Alpine's package instead of an unpinned clone.
- ACME certificates are requested once nginx is up; there is no temporary nginx any more.
- `<name>.pem` of an ACME certificate now holds the full chain.
- `addUser.sh` stores passwords as SHA-512 crypt. Existing entries keep working.

### Added

- ACME certificates and a rewritten entrypoint.
- Prometheus metrics.
- `MAINTENANCE_INTERVAL`: how often the running container checks certificates and log rotation.
- Integration tests for all three TLS modes.

### Fixed

- A certificate with less than 30 days left, and its private key, was replaced by a self-signed one.
- Certificates were renewed at container start only, and logs were never rotated: cron cannot run jobs without root.
- `addUser.sh` failed on a path that no longer exists, and about one password in eleven was stored unusable.
- nginx did not receive the stop signal and was killed.
- `ACME_CA_BUNDLE` had no effect.
- The compose example started another image on the wrong ports.

## Before 2.0

Released from [docker-nginx](https://github.com/joshua-schnabel/docker-nginx). 1.3.0 and 1.3.1 were development versions only.

### 1.2.0
- New Nginx Version 1.22.0

### 1.1.0
- Added conditional Caching
- Removend /media/data/snippets/caching.conf
- Fixed Logrotate

### 1.0.8
- Fix alpine and nginx version

### 1.0.7
- Added RateLimit Snippet

### 1.0.6
- Fixed missing metrics
- Update to automatic alpine selection
- Added RateLimit Snippet

### 1.0.5
- Added WebDav Snippet
- Added BasicAuth Snippet
- Switch to Alpine 3.13

### 1.0.4
- Fix truncate File error

### 1.0.3
- add TLS Strong snipped
- remove deamon error
- rewrite Readme

### 1.0.2
- Switch to github workflow
- update readme
- Fix tcp streams

### 1.0.1
- Fix request rate

### 1.0.0
- Fixed config
- added documentation
- Added logrotate
- Fix request rate

0.2.2-Beta
- Fix nginx.conf (remove lua)

0.2.1-Beta
- Reorder Dockerfile

0.2.0-Beta
- Added tls config (tls1.2 and tls1.3)

