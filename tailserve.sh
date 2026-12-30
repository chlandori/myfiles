#!/usr/bin/env bash
set -euo pipefail

tailscale serve --service=svc:files --https=443 https+insecure://127.0.0.1:9200
