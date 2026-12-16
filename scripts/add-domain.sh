#!/usr/bin/env bash
# Interactively adds a new domain, configures Nginx, and obtains a Let's Encrypt certificate.

set -e

# --- Helper Functions ---
print_header() {
  echo ""
  echo "### $1 ###"
}

print_success() {
  echo ""
  echo "=================================================================="
  echo "✅ Success! Your service is available at: https://$1"
  echo "=================================================================="
}

print_error() {
  echo "Error: $1" >&2
  exit 1
}

prompt_input() {
  local prompt_text=$1
  local var_name=$2
  read -p "$prompt_text" "$var_name"
  if [ -z "${!var_name}" ]; then
    print_error "Input cannot be empty."
  fi
}
# --- End Helper Functions ---


# --- Main Script ---
"$(dirname "$0")/compose.sh" exec -T nginx test -d /etc/letsencrypt || print_error "Start the production gateway first."
prompt_input "Enter the domain name (e.g., app.example.com): " DOMAIN
[[ $DOMAIN =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]*$ ]] || print_error "Invalid domain name."
prompt_input "Enter your email (for Let's Encrypt notifications): " EMAIL

echo ""
echo "How should the traffic be proxied?"
echo "  1) To another Docker container in the same network (recommended)"
echo "  2) To a port on the host machine (for non-Docker services)"
echo "  3) To another server by IP address (e.g., 192.168.0.10)"
read -p "Choose an option [1-3]: " PROXY_TYPE

CONFIG_FILE="nginx/conf.d/${DOMAIN}.conf"
TEMPLATE_FILE=""
TARGET_ADDRESS=""
SERVICE_NAME=""
SERVICE_PORT=""

case $PROXY_TYPE in
  1) # Docker Container
    TEMPLATE_FILE="nginx/templates/production.conf.template"
    prompt_input "Enter the Docker service name (from its docker-compose.yaml): " SERVICE_NAME
    prompt_input "Enter the service's internal port (e.g., 8000): " SERVICE_PORT
    ;;
  2) # Host Machine
    TEMPLATE_FILE="nginx/templates/ip.conf.template"
    TARGET_ADDRESS="host.docker.internal"
    prompt_input "Enter the port on the host machine (e.g., 8080): " SERVICE_PORT
    ;;
  3) # Custom IP
    TEMPLATE_FILE="nginx/templates/ip.conf.template"
    prompt_input "Enter the target server's IP address: " TARGET_ADDRESS
    prompt_input "Enter the port on the target server: " SERVICE_PORT
    ;;
  *)
    print_error "Invalid selection."
    ;;
esac

print_header "Step 1: Preparing Nginx Configuration"
[[ ${SERVICE_NAME:-$TARGET_ADDRESS} =~ ^[a-zA-Z0-9_.-]+$ ]] || print_error "Invalid proxy target."
[[ $SERVICE_PORT =~ ^[0-9]{1,5}$ ]] && (( 10#$SERVICE_PORT >= 1 && 10#$SERVICE_PORT <= 65535 )) ||
  print_error "Invalid port."

WORK_DIR=$(mktemp -d nginx/conf.d/.add.XXXXXX)
trap 'rm -rf "$WORK_DIR"' EXIT
sed -e "s/<DOMAIN>/$DOMAIN/g" -e "s/<SERVICE_NAME>/$SERVICE_NAME/g" \
    -e "s/<TARGET_ADDRESS>/$TARGET_ADDRESS/g" -e "s/<SERVICE_PORT>/$SERVICE_PORT/g" \
    "$TEMPLATE_FILE" > "$WORK_DIR/https"
awk '/server {/ && seen {exit} /server {/ {seen=1} {print}' "$WORK_DIR/https" > "$WORK_DIR/http"

reload_nginx() {
  "$(dirname "$0")/compose.sh" exec -T nginx nginx -t && "$(dirname "$0")/compose.sh" exec -T nginx nginx -s reload
}

rollback() {
  if [ -f "$WORK_DIR/previous" ]; then
    mv "$WORK_DIR/previous" "$CONFIG_FILE"
  else
    rm -f "$CONFIG_FILE"
  fi
  rm -rf "$WORK_DIR"
  reload_nginx
}

if [ -f "$CONFIG_FILE" ]; then
  cp "$CONFIG_FILE" "$WORK_DIR/previous"
fi
STAGING_ARG=""
read -p "Use Let's Encrypt staging server (for testing)? (y/n) " -n 1 -r
echo
if [[ $REPLY =~ ^[Yy]$ ]]; then
  STAGING_ARG="--staging"
fi

trap rollback EXIT
print_header "Step 2: Preparing HTTP challenge"
if [ ! -f "$WORK_DIR/previous" ]; then
  mv "$WORK_DIR/http" "$CONFIG_FILE"
  reload_nginx
fi

print_header "Step 3: Requesting Let's Encrypt Certificate for $DOMAIN"
if ! "$(dirname "$0")/compose.sh" run --rm certbot certonly --webroot -w /var/www/certbot \
  $STAGING_ARG \
  -d "$DOMAIN" --cert-name "$DOMAIN" \
  --email "$EMAIL" \
  --rsa-key-size 4096 \
  --agree-tos \
  --non-interactive; then
  print_header "ERROR: Certificate acquisition failed. Cleaning up..."
  print_error "Failed to obtain the certificate."
fi

print_header "Step 4: Restoring Full HTTPS Configuration"
mv "$WORK_DIR/https" "$CONFIG_FILE"

print_header "Step 5: Final Nginx Reload to Activate SSL"
reload_nginx
trap - EXIT
rm -rf "$WORK_DIR"

print_success "$DOMAIN"
