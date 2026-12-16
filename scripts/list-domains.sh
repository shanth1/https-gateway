#!/usr/bin/env bash
# Lists all domain configurations found in the nginx/conf.d directory.

echo "--- Configured Domains ---"
for config in nginx/conf.d/*.conf; do
  [ -f "$config" ] && basename "$config" .conf
done
exit 0
