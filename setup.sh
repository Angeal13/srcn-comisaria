#!/bin/bash
# setup.sh for srcn-comisaria (Station Node)
set -e
[[ $EUID -ne 0 ]] && echo "Error: Run as root (sudo)" && exit 1

APP_DIR=$(pwd)
read -p "Enter Station Name: " ST_NAME
read -p "Enter Station Code: " ST_CODE
read -p "Enter Provincial Node IP/URL: " PROV_URL
read -p "Enter Master Sync Token: " SYNC_TOK

echo "🚀 Installing SRCN STATION ($ST_NAME) in $APP_DIR..."
apt update && apt install -y python3.12 python3.12-venv nginx git openssl

# Standardize paths in config files
echo "--- Patching deployment configs with path: $APP_DIR ---"
if [ -f "deploy/srcn.service" ]; then
    sed -i "s|/opt/srcn|$APP_DIR|g" deploy/srcn.service
    sed -i "s|/opt/bioko_health|$APP_DIR|g" deploy/srcn.service
fi
if [ -f "deploy/nginx" ]; then
    sed -i "s|/opt/srcn|$APP_DIR|g" deploy/nginx
    sed -i "s|/opt/bioko_health|$APP_DIR|g" deploy/nginx
fi

# User & Folders
id bioko &>/dev/null || useradd -r -s /usr/sbin/nologin -d "$APP_DIR" bioko
mkdir -p "$APP_DIR/logs" "$APP_DIR/instance" "$APP_DIR/backups" "$APP_DIR/uploads" "$APP_DIR/reports"
chown -R bioko:bioko "$APP_DIR"

# App Setup
python3.12 -m venv venv
./venv/bin/pip install --upgrade pip
./venv/bin/pip install -r requirements.txt

# Config
cp .env.template .env
SEC_KEY=$(python3 -c "import secrets; print(secrets.token_hex(32))")
sed -i "s|SECRET_KEY=.*|SECRET_KEY=$SEC_KEY|" .env
sed -i "s|STATION_NAME=.*|STATION_NAME=$ST_NAME|" .env
sed -i "s|STATION_CODE=.*|STATION_CODE=$ST_CODE|" .env
sed -i "s|PROVINCIAL_NODE_URL=.*|PROVINCIAL_NODE_URL=$PROV_URL|" .env
sed -i "s|SYNC_API_TOKEN=.*|SYNC_API_TOKEN=$SYNC_TOK|" .env
# SQLite path update
sed -i "s|/opt/srcn/srcn.db|$APP_DIR/srcn.db|g" .env

# Initialize DB
if [ -f "scripts/seed_db.py" ]; then
    ./venv/bin/python scripts/seed_db.py
else
    ./venv/bin/python -c "from app import create_app; from app.models.models import db; app = create_app('production'); app.app_context().push(); db.create_all()"
fi

# SSL & Services
mkdir -p /etc/ssl/srcn
openssl req -x509 -nodes -days 365 -newkey rsa:2048 -keyout /etc/ssl/srcn/privkey.pem -out /etc/ssl/srcn/fullchain.pem -subj "/C=GQ/CN=$ST_CODE.srcn.local"
if [ -f "deploy/nginx" ]; then
    sed -i 's/# ssl_certificate/ssl_certificate/g' deploy/nginx
    cp deploy/nginx /etc/nginx/sites-available/srcn
    ln -sf /etc/nginx/sites-available/srcn /etc/nginx/sites-enabled/
fi

if [ -f "deploy/srcn.service" ]; then
    cp deploy/srcn.service /etc/systemd/system/
    systemctl daemon-reload
    systemctl enable nginx srcn
    systemctl restart nginx srcn
fi

echo "✅ SRCN STATION SETUP COMPLETE"
