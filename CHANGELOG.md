# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Flutter 3.50.3 base (Dart 3.14.3)
- GitHub Actions CI/CD pipelines for app, push server, code scanning
- Android release signing (keystore via env vars or key.properties)
- iOS provisioning with ExportOptions plists, entitlements, TestFlight support
- Dependabot automation (pub, pip, docker, github-actions, gradle)
- Trivy filesystem scan + SARIF reporting
- Release script (`scripts/bump-version.sh`)
- Documentation (README, architecture ADRs, CI docs)
