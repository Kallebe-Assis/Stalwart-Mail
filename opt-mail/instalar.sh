#!/usr/bin/env bash
# Instalação inicial do servidor de e-mail (Stalwart + SnappyMail + Caddy + Cockpit)
# Uso: sudo /opt/mail/instalar.sh
set -euo pipefail

# === VARIÁVEIS DO PROJETO ===
MAIL_HOST="mail-stalwart.origemdigital.com.br"    # FQDN do servidor (webmail, MX, PTR, certificado)
MAIL_DOMAIN="origemdigital.com.br"           # Domínio dos endereços de e-mail
ACME_EMAIL="postmaster@origemdigital.com.br" # Avisos do Let's Encrypt
ADMIN_SUBNET="45.235.84.0/22"                # Quem pode abrir SSH, Cockpit e painéis
STALWART_TAG="v1"                            # Tag recomendada pela Stalwart; para fixar, use a versão exata (ex.: v1.3.1) conferida no Docker Hub
MAIL_DIR="/opt/mail"
# ============================

if [ "$(id -u)" -ne 0 ]; then echo "Rode como root (sudo)."; exit 1; fi

if [ "$(dirname "$(readlink -f "$0")")" != "${MAIL_DIR}" ]; then
  echo "AVISO: os scripts devem ficar em ${MAIL_DIR}. Copie a pasta para lá antes de instalar."
  exit 1
fi

echo "Este script vai remover SSH e Cockpit da zona pública do firewall e liberar"
echo "apenas a rede ${ADMIN_SUBNET}. Conexão SSH atual: ${SSH_CLIENT:-console local}"
read -rp "Você está conectado a partir dessa rede (ou pelo console do Proxmox)? (s/N): " OK
[[ "${OK}" =~ ^[sS]$ ]] || { echo "Cancelado."; exit 0; }

echo ">>> [1/7] Atualizando sistema e instalando pacotes base..."
apt update && apt upgrade -y
apt install -y curl ca-certificates gnupg tar rclone dnsutils netcat-openbsd \
               firewalld cockpit cockpit-storaged

echo ">>> [2/7] Instalando Docker e Docker Compose..."
if ! command -v docker >/dev/null 2>&1; then
  curl -fsSL https://get.docker.com | sh
fi
systemctl enable --now docker

echo ">>> [3/7] Criando estrutura em ${MAIL_DIR}..."
mkdir -p "${MAIL_DIR}"/{stalwart-etc/tls,stalwart-data,snappymail-data,caddy-data,caddy-config}
cd "${MAIL_DIR}"
# A imagem do Stalwart roda como usuário "stalwart" (uid/gid 2000), não root
chown -R 2000:2000 stalwart-etc stalwart-data

cat > .env <<EOF
MAIL_HOST=${MAIL_HOST}
MAIL_DOMAIN=${MAIL_DOMAIN}
ACME_EMAIL=${ACME_EMAIL}
ADMIN_SUBNET=${ADMIN_SUBNET}
STALWART_TAG=${STALWART_TAG}
EOF
chmod 600 .env

# Heredocs com 'EOF' entre aspas: nada é expandido aqui; o Compose e o Caddy leem as variáveis do .env.
cat > Caddyfile <<'EOF'
{
	email {$ACME_EMAIL}
	# Força Let's Encrypt (sem fallback para ZeroSSL), para o caminho do certificado ser previsível
	acme_ca https://acme-v02.api.letsencrypt.org/directory
}

# Webmail público
{$MAIL_HOST} {
	encode zstd gzip

	# Painel admin do SnappyMail (/?admin) só da rede administrativa
	@snappy_admin_externo {
		expression `{http.request.uri.query}.startsWith('admin')`
		not remote_ip {$ADMIN_SUBNET}
	}
	respond @snappy_admin_externo 403

	reverse_proxy snappymail:8888
}

# Painel do Stalwart — somente rede administrativa
{$MAIL_HOST}:8443 {
	@externo not remote_ip {$ADMIN_SUBNET}
	respond @externo 403

	reverse_proxy stalwart:8080
}
EOF

cat > docker-compose.yml <<'EOF'
services:
  stalwart:
    image: stalwartlabs/stalwart:${STALWART_TAG}
    container_name: stalwart
    restart: unless-stopped
    init: true
    environment:
      # Endereço que o navegador usa para o painel; o login (OAuth) só é aceito nesse endereço
      - STALWART_PUBLIC_URL=https://${MAIL_HOST}:8443
    ports:
      - "25:25"
      - "465:465"
      - "587:587"
      - "993:993"
      - "127.0.0.1:8080:8080"   # só local; acesso externo passa pelo Caddy (8443)
    volumes:
      - ./stalwart-etc:/etc/stalwart
      - ./stalwart-data:/var/lib/stalwart
    networks:
      default:
        aliases:
          - ${MAIL_HOST}       # SnappyMail conecta pelo FQDN direto no container (TLS com nome correto)

  snappymail:
    image: djmaze/snappymail:latest
    container_name: snappymail
    restart: unless-stopped
    volumes:
      - ./snappymail-data:/var/lib/snappymail
    depends_on:
      - stalwart

  caddy:
    image: caddy:2
    container_name: caddy
    restart: unless-stopped
    ports:
      - "80:80"
      - "443:443"
      - "8443:8443"
    environment:
      - MAIL_HOST=${MAIL_HOST}
      - ACME_EMAIL=${ACME_EMAIL}
      - ADMIN_SUBNET=${ADMIN_SUBNET}
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - ./caddy-data:/data
      - ./caddy-config:/config
    depends_on:
      - snappymail
      - stalwart
EOF

echo ">>> [4/7] Configurando hostname..."
hostnamectl set-hostname "${MAIL_HOST}"
# Garante que o próprio nome resolva localmente (evita "sudo: não foi possível resolver máquina")
MAIL_IP="$(ip -4 route get 1.1.1.1 | awk '{for(i=1;i<=NF;i++) if($i=="src") print $(i+1)}')"
sed -i '/^127\.0\.1\.1\s/d' /etc/hosts
sed -i "/\s${MAIL_HOST//./\\.}\(\s\|$\)/d" /etc/hosts
echo "${MAIL_IP} ${MAIL_HOST} ${MAIL_HOST%%.*}" >> /etc/hosts

echo ">>> [5/7] Ativando Cockpit e firewalld (SSH e Cockpit só da rede admin)..."
systemctl enable --now firewalld cockpit.socket

# Tira SSH e Cockpit da zona pública (o padrão do Debian libera para qualquer IP)
firewall-cmd --permanent --zone=public --remove-service=ssh     || true
firewall-cmd --permanent --zone=public --remove-service=cockpit || true

# Libera SSH e Cockpit apenas para a rede administrativa
firewall-cmd --permanent --zone=public --add-rich-rule="rule family='ipv4' source address='${ADMIN_SUBNET}' service name='ssh' accept"
firewall-cmd --permanent --zone=public --add-rich-rule="rule family='ipv4' source address='${ADMIN_SUBNET}' service name='cockpit' accept"

# Portas dos containers: o Docker publica por conta própria (ignora o firewalld).
# Ficam declaradas aqui apenas para documentação no Cockpit.
for PORT in 25 465 587 993 80 443 8443; do
  firewall-cmd --permanent --zone=public --add-port="${PORT}/tcp"
done

firewall-cmd --reload
systemctl restart docker   # Docker recria suas regras depois do reload do firewalld

echo ">>> [6/7] Subindo containers..."
docker compose up -d

echo ">>> [7/7] Concluído!"
echo " - Webmail:          https://${MAIL_HOST}"
echo " - Painel Stalwart:  https://${MAIL_HOST}:8443/admin  (só ${ADMIN_SUBNET})"
echo " - Cockpit:          https://${MAIL_HOST}:9090        (só ${ADMIN_SUBNET})"
echo
echo "Senha inicial do Stalwart:"
echo "  docker logs stalwart 2>&1 | grep -A8 'bootstrap mode'"
echo "Depois que o Caddy emitir o certificado (1-2 min), rode:"
echo "  ${MAIL_DIR}/sincronizar_certificado.sh"
