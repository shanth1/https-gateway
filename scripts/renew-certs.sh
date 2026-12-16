#!/usr/bin/env bash
# Forces an attempt to renew all managed SSL certificates.

echo "### Forcing renewal attempt for all certificates... ###"
"$(dirname "$0")/compose.sh" run --rm certbot renew --force-renewal --deploy-hook 'touch /var/www/certbot/.reload-nginx'
