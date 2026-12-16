#!/usr/bin/env bash
# Interactively removes a domain's configuration and its SSL certificate.

set -e

# Get a list of configured domains
DOMAINS=()
for config in nginx/conf.d/*.conf; do
  [ -f "$config" ] && DOMAINS+=("$(basename "$config" .conf)")
done

if [ ${#DOMAINS[@]} -eq 0 ]; then
  echo "No configured domains found to remove."
  exit 0
fi

echo "Which domain would you like to remove?"
select DOMAIN in "${DOMAINS[@]}"; do
  if [ -n "$DOMAIN" ]; then
    break
  else
    echo "Invalid selection. Please try again."
  fi
done

echo ""
read -p "Are you sure you want to remove $DOMAIN and its certificate? (y/n) " -n 1 -r
echo
if [[ ! $REPLY =~ ^[Yy]$ ]]; then
    echo "Removal cancelled."
    exit 1
fi

echo ""
echo "### Removing Nginx configuration for $DOMAIN... ###"
if ! "$(dirname "$0")/compose.sh" exec -T nginx test -d /etc/letsencrypt; then
  echo "Start the production gateway first." >&2
  exit 1
fi
CONFIG_FILE="nginx/conf.d/${DOMAIN}.conf"
BACKUP=$(mktemp nginx/conf.d/.remove.XXXXXX)
mv "$CONFIG_FILE" "$BACKUP"
if ! "$(dirname "$0")/compose.sh" exec -T nginx nginx -t || ! "$(dirname "$0")/compose.sh" exec -T nginx nginx -s reload; then
  mv "$BACKUP" "$CONFIG_FILE"
  exit 1
fi
rm "$BACKUP"

echo "### Deleting Let's Encrypt certificate for $DOMAIN... ###"
if ! "$(dirname "$0")/compose.sh" run --rm certbot delete --non-interactive --cert-name "$DOMAIN"; then
  echo "Domain removed, but certificate deletion failed for $DOMAIN." >&2
  exit 1
fi

echo ""
echo "=================================================================="
echo "✅ Done! Domain $DOMAIN has been successfully removed."
echo "=================================================================="
