#!/bin/bash
# sdata/lib/compat-debian.sh
# Retired legacy helper: regex-rewriting QML syntax is unsafe and corrupts
# JavaScript object literals. Retained as a safe no-op for backwards compatibility.
echo -e "\033[0;34m[compat]: Legacy QML regex downgrade is retired; skipping.\033[0m"
exit 0
