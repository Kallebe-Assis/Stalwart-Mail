#!/usr/bin/env bash
# Copia o certificado do Caddy para o Stalwart e recarrega o Stalwart quando ele muda.
# Agendado no cron diariamente (ver LEIA-ME.md).
set -euo pipefail

MAIL_DIR="/opt/mail"
# shellcheck source=/dev/null
source "${MAIL_DIR}/.env"

ORIGEM="${MAIL_DIR}/caddy-data/caddy/certificates/acme-v02.api.letsencrypt.org-directory/${MAIL_HOST}"
DESTINO="${MAIL_DIR}/stalwart-etc/tls"

if [ ! -f "${ORIGEM}/${MAIL_HOST}.crt" ]; then
  echo "Certificado ainda não emitido pelo Caddy (${ORIGEM}). Verifique: docker logs caddy"
  exit 1
fi

mkdir -p "${DESTINO}"

if cmp -s "${ORIGEM}/${MAIL_HOST}.crt" "${DESTINO}/fullchain.pem"; then
  echo "Certificado já está atualizado."
  exit 0
fi

# Mesmo dono da pasta de config do Stalwart, para o container conseguir ler a chave
DONO="$(stat -c '%u:%g' "${MAIL_DIR}/stalwart-etc")"
install -m 644 -o "${DONO%%:*}" -g "${DONO##*:}" "${ORIGEM}/${MAIL_HOST}.crt" "${DESTINO}/fullchain.pem"
install -m 600 -o "${DONO%%:*}" -g "${DONO##*:}" "${ORIGEM}/${MAIL_HOST}.key" "${DESTINO}/privkey.pem"

# HUP = recarregar configuração e certificados, sem interromper conexões abertas
docker kill -s HUP stalwart >/dev/null
echo "Certificado atualizado e Stalwart recarregado ($(date))."
