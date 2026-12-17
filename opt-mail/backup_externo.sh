#!/usr/bin/env bash
# Backup consistente (Stalwart parado por alguns segundos) + envio opcional ao Google Drive via rclone.
set -euo pipefail

MAIL_DIR="/opt/mail"
BACKUP_LOCAL_DIR="/var/backups/mail"
DATA="$(date +%Y-%m-%d_%H-%M-%S)"
ARQUIVO="backup-mail-${DATA}.tar.gz"
RETENCAO_DIAS=7

# Destino externo no rclone. Vazio = só backup local.
# Para o Google Drive, depois de configurar (ver LEIA-ME.md): RCLONE_REMOTE="gdrive:Backups/servidor-email"
RCLONE_REMOTE=""

mkdir -p "${BACKUP_LOCAL_DIR}"
chmod 700 "${BACKUP_LOCAL_DIR}"
cd "${MAIL_DIR}"

echo ">>> Parando o Stalwart para cópia consistente..."
docker compose stop stalwart
trap 'docker compose start stalwart >/dev/null' EXIT

tar -czf "${BACKUP_LOCAL_DIR}/${ARQUIVO}" -C "${MAIL_DIR}" \
  .env docker-compose.yml Caddyfile ./*.sh \
  stalwart-etc stalwart-data snappymail-data caddy-data

docker compose start stalwart
trap - EXIT
echo ">>> Stalwart de volta no ar."

if [ -n "${RCLONE_REMOTE}" ]; then
  echo ">>> Enviando para ${RCLONE_REMOTE}..."
  rclone copy "${BACKUP_LOCAL_DIR}/${ARQUIVO}" "${RCLONE_REMOTE}"
  # Retenção também no destino externo (30 dias)
  rclone delete "${RCLONE_REMOTE}" --min-age 30d --include "backup-mail-*.tar.gz"
fi

echo ">>> Removendo backups locais com mais de ${RETENCAO_DIAS} dias..."
find "${BACKUP_LOCAL_DIR}" -name "backup-mail-*.tar.gz" -type f -mtime +"${RETENCAO_DIAS}" -delete

echo ">>> Backup concluído: ${BACKUP_LOCAL_DIR}/${ARQUIVO}"
