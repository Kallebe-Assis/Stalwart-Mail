#!/usr/bin/env bash
# Atualização segura: backup antes, depois baixa imagens novas e recria os containers.
set -euo pipefail

MAIL_DIR="/opt/mail"
cd "${MAIL_DIR}"

echo ">>> Imagem atual do Stalwart:"
docker inspect stalwart --format '{{.Config.Image}} (criada em {{.Created}})' 2>/dev/null || true
echo
echo "ATENÇÃO: antes de continuar, leia as notas da versão nova em"
echo "  https://github.com/stalwartlabs/stalwart/releases"
echo "Algumas versões 1.x pedem um reinício com variável extra (ex.: STALWART_UPDATE_ROLE_PERMISSIONS=true)."
read -rp "Continuar com a atualização? (s/N): " OK
[[ "${OK}" =~ ^[sS]$ ]] || { echo "Cancelado."; exit 0; }

echo ">>> Backup antes da atualização..."
if ! "${MAIL_DIR}/backup_externo.sh"; then
  echo "ERRO: backup falhou. Atualização abortada."; exit 1
fi

echo ">>> Baixando novas imagens..."
docker compose pull

echo ">>> Recriando containers (dados preservados)..."
docker compose up -d --remove-orphans

echo ">>> Removendo imagens antigas..."
docker image prune -f

docker compose ps
