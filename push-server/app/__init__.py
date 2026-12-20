"""Paperdeck push server."""

import os

# Release images get the git tag via the VERSION build arg (Dockerfile); local runs fall back to the package version.
__version__ = os.environ.get("PAPERDECK_BUILD_VERSION", "").removeprefix("v") or "0.1.0"
