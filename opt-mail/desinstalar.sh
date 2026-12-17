#!/usr/bin/env bash
# Remoção controlada dos containers, com opção de apagar os dados.
set -euo pipefail

MAIL_DIR="/opt/mail"

read -rp "Parar e remover os containers de e-mail? (s/N): " CONFIRM
[[ "${CONFIRM}" =~ ^[sS]$ ]] || { echo "Operação cancelada."; exit 0; }

if [ -d "${MAIL_DIR}" ]; then
  cd "${MAIL_DIR}"
  docker compose down --remove-orphans
fi

read -rp "APAGAR TODOS OS DADOS (e-mails, contas, certificados) em ${MAIL_DIR}? Digite APAGAR para confirmar: " WIPE
if [ "${WIPE}" = "APAGAR" ]; then
  rm -rf "${MAIL_DIR:?}"/{stalwart-etc,stalwart-data,snappymail-data,caddy-data,caddy-config}
  echo ">>> Dados apagados. Backups em /var/backups/mail foram mantidos."
else
  echo ">>> Dados preservados em ${MAIL_DIR}."
fi
