# Arquitetura e Implantação: Servidor de E-mail Corporativo para ISP

Documento técnico completo e consolidado para implantação de um servidor de e-mail self-hosted enxuto, seguro, de rápida instalação e preparado para crescimento e automações futuras.

---

## 1. Visão Geral, Ideia e Objetivo do Projeto

* **O que é:** Servidor de e-mail corporativo próprio, leve e moderno, baseado em **Stalwart Mail Server + SnappyMail + Caddy + Cockpit** rodando em **Docker** sobre **Debian 12** em uma **VM KVM no Proxmox VE**.
* **Cenário do Provedor (ISP):**
  * Aproximadamente **3.000 assinantes** na base do provedor.
  * **5 pessoas na administração** que usarão as contas corporativas de e-mail diariamente.
* **Escopo atual (Fase 1):**
  * Foco exclusivo em e-mail corporativo estável, rápido de implantar e com baixo consumo de recursos.
  * **Sem automações externas nesta etapa.**
  * Telas de gestão prontas para: contas e e-mails personalizados (aliases/grupos), permissões, cotas, filas, DNS (geração de DKIM/SPF/DMARC), proxy reverso/SSL, rede do Linux, firewall e dashboard rápido do servidor (CPU, RAM, disco e quantidade de e-mails).
* **Preparado para o futuro (Fase 2):**
  * Quando o provedor decidir integrar com ERP, sistema de chamados ou painel próprio, o **Stalwart** já oferece **API nativa e protocolo JMAP (JSON sobre HTTP/WebSocket)** prontos para uso — sem necessidade de migrar de servidor.
  * Não é recomendado criar um webmail do zero com IA para o uso diário (por conta de segurança/XSS, HTML quebrado, anexos MIME e sincronização IMAP); a recomendação é manter o **SnappyMail** para a equipe e usar o tempo de desenvolvimento apenas nas futuras automações via API/JMAP.

---

## 2. Stack Tecnológica e Responsabilidade de Cada Camada

| Componente | Tecnologia | Papel no Ambiente |
| :--- | :--- | :--- |
| **Virtualização** | Proxmox VE (VM KVM) | Isolamento, snapshots e backups consistentes da VM. |
| **Sistema Operacional** | Debian 12 (Bookworm) | Estabilidade, baixo consumo e suporte nativo ao Cockpit e Docker. |
| **Servidor de E-mail (MTA/MDA/IMAP/JMAP)** | `stalwartlabs/mail-server` (Rust) | Recebe, armazena, envia e autentica e-mails. Gerencia domínios, contas, aliases, cotas, antispam, filas, geração de DKIM e emissão de SSL/TLS para SMTP/IMAP. |
| **Webmail** | `djmaze/snappymail` | Interface web leve e moderna (sem banco de dados externo obrigatório) para as 5 pessoas lerem e responderem e-mails no navegador. |
| **Proxy Reverso & SSL Web** | `caddy:latest` | Publica o webmail em HTTPS (`443`) com emissão e renovação automática de certificado Let's Encrypt. |
| **Painel de Sistema Operacional** | **Cockpit** (nativo Debian 12) + `firewalld` | Dashboard rápido de CPU, RAM, disco, rede, logs, serviços, terminal web e gerenciamento visual de regras de firewall do Linux. |
| **Orquestração** | Docker + Docker Compose | Implantação rápida em poucos minutos, isolamento e atualização simplificada. |

---

## 3. Infraestrutura no Proxmox VE

* **Tipo de virtualização:** **VM dedicada (KVM)** — *não utilizar LXC para evitar conflitos de Docker, `nesting`, permissões de rede e firewall*.
* **Sistema Operacional:** **Debian 12 (Bookworm)** — instalação mínima (sem interface gráfica).
* **Dimensionamento recomendado:**
  * **vCPU:** `1 vCPU` (expansível para `2` se houver uso intenso futuro).
  * **Memória RAM:** `2 GB` (o conjunto completo consome muito menos que isso em repouso e atende 5 contas com folga).
  * **Armazenamento:** `50 GB` (VirtIO SCSI, SSD/NVMe recomendado, `discard=on`), expansível conforme a retenção das caixas.
* **Rede:**
  * **IP Público Estático (`/32` dedicado):** Nunca compartilhar este IP com CGNAT ou tráfego de clientes residenciais.
  * **Hostname (FQDN):** `mail.seudominio.com.br`

---

## 4. Mapa Completo de Portas e Políticas de Firewall

Todas as portas operam no **mesmo IP público**, separadas por função e origem permitida:

| Porta / Protocolo | Serviço | Origem Permitida | Finalidade |
| :--- | :--- | :--- | :--- |
| `25/TCP` | Stalwart (SMTP) | `0.0.0.0/0` (Público) | Recebimento e envio entre servidores de e-mail na internet |
| `465/TCP` | Stalwart (SMTPS) | `0.0.0.0/0` (Público) | Envio autenticado com TLS implícito (Outlook, celular, etc.) |
| `587/TCP` | Stalwart (Submission) | `0.0.0.0/0` (Público) | Envio autenticado com STARTTLS |
| `993/TCP` | Stalwart (IMAPS) | `0.0.0.0/0` (Público) | Leitura segura de e-mails por clientes externos |
| `80/TCP` | Caddy (HTTP) | `0.0.0.0/0` (Público) | Validação HTTP-01 do Let's Encrypt e redirecionamento para HTTPS |
| `443/TCP` | Caddy (HTTPS) | `0.0.0.0/0` (Público) | Acesso público ao Webmail (`webmail.seudominio.com.br`) |
| `22/TCP` | SSH | **Apenas Rede Interna / VPN** | Administração via terminal |
| `8080/TCP` | Stalwart Admin Web | **Apenas Rede Interna / VPN** | Painel de gestão de contas, domínios, aliases, DKIM e filas |
| `9090/TCP` | Cockpit | **Apenas Rede Interna / VPN** | Dashboard do servidor, rede, disco, logs e firewall |

> **Regra de ouro de rede:** Certifique-se de que a **porta `25/TCP` esteja desbloqueada tanto na entrada quanto na saída** no roteador de borda/firewall do provedor.

---

## 5. Detalhamento das Telas de Configuração

### A. Painel Administrativo do Stalwart (`http://<IP_DA_VM>:8080`)
* **Domínios e DNS:** Cadastro do domínio principal do ISP. O próprio Stalwart gera e exibe a chave pública **DKIM** e os registros recomendados para copiar e colar no DNS autoritativo.
* **Contas e E-mails Personalizados (Aliases / Grupos / Catch-all):**
  * Criação das **5 caixas principais** com nome, senha e cota individual de armazenamento.
  * Criação de **aliases** (ex.: `noc@`, `financeiro@`, `suporte@`, `comercial@`, `abuse@`, `postmaster@` entregando na caixa principal desejada) e listas/grupos de distribuição.
* **Permissões e Segurança:** Controle de acesso por conta, bloqueio temporário, política de senhas, limites de envio por hora/dia e regras antispam.
* **Filas e Métricas:** Visualização da quantidade de e-mails recebidos/enviados, fila de entrega pendente, erros de entrega e logs detalhados.
* **Certificado TLS de E-mail:** Configuração ACME/Let's Encrypt para emissão e renovação automática dos certificados nas portas `465`, `587` e `993`.

### B. Painel do Servidor — Cockpit (`https://<IP_DA_VM>:9090`)
* **Dashboard rápido:** Gráficos em tempo real de **CPU, memória RAM, uso de disco e tráfego de rede**.
* **Rede:** Alteração e inspeção de interfaces, IP, gateway, DNS do sistema e rotas.
* **Firewall (`firewalld`):** Criação, ativação e auditoria visual das regras de entrada/saída por porta e IP de origem.
* **Armazenamento e Serviços:** Monitoramento de espaço em `/opt/mail`, status de serviços e terminal web integrado.

### C. Webmail — SnappyMail (`https://webmail.seudominio.com.br`)
* Interface leve e responsiva (desktop e celular) para leitura, resposta, pastas, busca e anexos das 5 contas.
* Suporte a múltiplas contas no mesmo login.
* **Painel admin do SnappyMail** (`https://webmail.seudominio.com.br/?admin`): usado apenas na instalação inicial para apontar o servidor IMAP (`stalwart:993` SSL) e SMTP (`stalwart:465` SSL ou `stalwart:587` STARTTLS) e definir o tamanho máximo de anexos.

---

## 6. Requisitos Obrigatórios de DNS (Entregabilidade)

Configure no servidor DNS autoritativo do seu domínio antes de iniciar os envios reais:

| Tipo | Nome (Host) | Valor | Prioridade / Obs. |
| :--- | :--- | :--- | :--- |
| `A` | `mail.seudominio.com.br` | `<IP_PUBLICO_DA_VM>` | Endereço do servidor de e-mail |
| `A` | `webmail.seudominio.com.br` | `<IP_PUBLICO_DA_VM>` | Endereço do SnappyMail |
| `MX` | `@` | `mail.seudominio.com.br` | Prioridade `10` |
| `PTR` | `<IP_PUBLICO_DA_VM>` | `mail.seudominio.com.br` | **DNS Reverso** no bloco do provedor |
| `TXT` | `@` | `v=spf1 mx a:mail.seudominio.com.br -all` | Registro SPF |
| `TXT` | `<seletor>._domainkey` | `v=DKIM1; k=rsa; p=...` | Gerado no painel do Stalwart |
| `TXT` | `_dmarc` | `v=DMARC1; p=quarantine; rua=mailto:postmaster@seudominio.com.br` | Política DMARC |

> **Boa prática para ISP (quando houver disparos em massa no futuro):** Para enviar faturas, boletos e avisos de manutenção para os 3.000 assinantes, utilize um **subdomínio separado** (ex.: `@avisos.seudominio.com.br` ou `@fatura.seudominio.com.br`) e, preferencialmente, um **SMTP Relay** externo (Amazon SES, Brevo ou Mailgun). Isso impede que eventuais marcações de spam sujem a reputação dos e-mails corporativos das 5 pessoas.

---

## 7. Estrutura de Diretórios na VM

```text
/opt/mail/
├── docker-compose.yml       # Orquestração do Stalwart, SnappyMail e Caddy
├── Caddyfile                # Proxy reverso e SSL automático do webmail
├── stalwart-data/           # Dados, banco embutido, configurações e caixas de e-mail
├── snappymail-data/         # Configurações e temas do webmail
├── caddy-data/              # Certificados SSL do Caddy
├── caddy-config/            # Cache de configuração do Caddy
├── instalar.sh              # Instalação inicial completa
├── atualizar.sh             # Atualização segura com backup prévio
├── desinstalar.sh           # Remoção controlada
└── backup_externo.sh        # Backup compactado e envio para destino externo (rclone/S3/etc.)
```

---

## 8. Instalação Rápida (Passo a Passo)

1. Suba a VM **Debian 12** no Proxmox (`1 vCPU`, `2 GB RAM`, `50 GB disco`) com o IP público `/32` configurado.
2. Crie o diretório `/opt/mail` e salve os scripts abaixo (`instalar.sh`, `atualizar.sh`, `desinstalar.sh`, `backup_externo.sh`).
3. Ajuste as variáveis `WEBMAIL_DOMAIN`, `ADMIN_SUBNET` e `RCLONE_REMOTE` no topo dos scripts.
4. Dê permissão e execute:
   ```bash
   chmod +x /opt/mail/*.sh
   sudo /opt/mail/instalar.sh
   ```
5. Obtenha a senha inicial do administrador do Stalwart nos logs:
   ```bash
   docker logs stalwart 2>&1 | grep -i password
   ```

---

## 9. Scripts de Automação e Manutenção

### 9.1 `instalar.sh`
```bash
#!/usr/bin/env bash
set -euo pipefail

# === AJUSTE ESTAS VARIÁVEIS ANTES DE EXECUTAR ===
WEBMAIL_DOMAIN="webmail.seudominio.com.br"
ADMIN_SUBNET="10.0.0.0/8"   # Ex: sua rede interna ou faixa da VPN (CIDR)
MAIL_DIR="/opt/mail"
# ================================================

echo ">>> [1/6] Atualizando sistema e instalando pacotes base..."
apt update && apt upgrade -y
apt install -y curl ca-certificates gnupg ufw cockpit cockpit-networkmanager cockpit-storaged firewalld tar rclone

echo ">>> [2/6] Instalando Docker e Docker Compose..."
if ! command -v docker >/dev/null 2>&1; then
  curl -fsSL https://get.docker.com | sh
fi
systemctl enable --now docker

echo ">>> [3/6] Configurando estrutura de diretórios em ${MAIL_DIR}..."
mkdir -p "${MAIL_DIR}"/{stalwart-data,snappymail-data,caddy-data,caddy-config}

cat <<EOF > "${MAIL_DIR}/Caddyfile"
${WEBMAIL_DOMAIN} {
    reverse_proxy snappymail:8888
}
EOF

cat <<'EOF' > "${MAIL_DIR}/docker-compose.yml"
services:
  stalwart:
    image: stalwartlabs/mail-server:latest
    container_name: stalwart
    restart: unless-stopped
    ports:
      - "25:25"
      - "465:465"
      - "587:587"
      - "993:993"
      - "8080:8080"
    volumes:
      - ./stalwart-data:/opt/stalwart-mail

  snappymail:
    image: djmaze/snappymail:latest
    container_name: snappymail
    restart: unless-stopped
    volumes:
      - ./snappymail-data:/var/lib/snappymail

  caddy:
    image: caddy:latest
    container_name: caddy
    restart: unless-stopped
    ports:
      - "80:80"
      - "443:443"
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - ./caddy-data:/data
      - ./caddy-config:/config
    depends_on:
      - snappymail
EOF

echo ">>> [4/6] Ativando Cockpit e Firewalld..."
systemctl enable --now cockpit.socket firewalld

# Portas públicas de e-mail e webmail
for PORT in 25 465 587 993 80 443; do
  firewall-cmd --permanent --add-port="${PORT}/tcp"
done

# Portas administrativas restritas à rede interna/VPN
for ADMIN_PORT in 22 8080 9090; do
  firewall-cmd --permanent --add-rich-rule="rule family='ipv4' source address='${ADMIN_SUBNET}' port port='${ADMIN_PORT}' protocol='tcp' accept"
done

firewall-cmd --reload

echo ">>> [5/6] Subindo containers..."
cd "${MAIL_DIR}"
docker compose up -d

echo ">>> [6/6] Concluído!"
echo " - Webmail:         https://${WEBMAIL_DOMAIN}"
echo " - Stalwart Admin:  http://<IP_DA_VM>:8080  (restrito a ${ADMIN_SUBNET})"
echo " - Cockpit (Linux): https://<IP_DA_VM>:9090 (restrito a ${ADMIN_SUBNET})"
echo " - Para ver a senha inicial do Stalwart: docker logs stalwart"
```

### 9.2 `atualizar.sh`
```bash
#!/usr/bin/env bash
set -euo pipefail

MAIL_DIR="/opt/mail"
cd "${MAIL_DIR}"

echo ">>> Gerando backup de segurança antes da atualização..."
if [ -x "${MAIL_DIR}/backup_externo.sh" ]; then
  "${MAIL_DIR}/backup_externo.sh" || echo "AVISO: Backup externo falhou, verifique o log antes de continuar."
fi

echo ">>> Baixando novas imagens..."
docker compose pull

echo ">>> Recriando containers sem perda de configuração..."
docker compose up -d --remove-orphans

echo ">>> Removendo imagens antigas não utilizadas..."
docker image prune -f

echo ">>> Status atual dos containers:"
docker compose ps
```

### 9.3 `desinstalar.sh`
```bash
#!/usr/bin/env bash
set -euo pipefail

MAIL_DIR="/opt/mail"

read -rp "Tem certeza que deseja parar e remover os containers de e-mail? (s/N): " CONFIRM
if [[ ! "${CONFIRM}" =~ ^[sS]$ ]]; then
  echo "Operação cancelada."
  exit 0
fi

if [ -d "${MAIL_DIR}" ]; then
  cd "${MAIL_DIR}"
  docker compose down --remove-orphans
fi

read -rp "Deseja APAGAR TODOS OS DADOS (e-mails, contas e certificados) em ${MAIL_DIR}? (s/N): " WIPE
if [[ "${WIPE}" =~ ^[sS]$ ]]; then
  rm -rf "${MAIL_DIR}/stalwart-data" "${MAIL_DIR}/snappymail-data" "${MAIL_DIR}/caddy-data" "${MAIL_DIR}/caddy-config"
  echo ">>> Dados apagados."
else
  echo ">>> Dados preservados em ${MAIL_DIR}."
fi

echo ">>> Desinstalação concluída."
```

### 9.4 `backup_externo.sh`
```bash
#!/usr/bin/env bash
set -euo pipefail

MAIL_DIR="/opt/mail"
BACKUP_LOCAL_DIR="/var/backups/mail"
DATA="$(date +%Y-%m-%d_%H-%M-%S)"
ARQUIVO="backup-mail-${DATA}.tar.gz"
RETENCAO_DIAS=7

# Defina o remote já configurado no rclone (ex: r2:meu-bucket/mail ou gdrive:backups/mail)
# Deixe vazio se quiser manter apenas backup local nesta etapa.
RCLONE_REMOTE=""

mkdir -p "${BACKUP_LOCAL_DIR}"

echo ">>> Compactando dados de ${MAIL_DIR}..."
tar -czf "${BACKUP_LOCAL_DIR}/${ARQUIVO}" \
  -C "${MAIL_DIR}" \
  docker-compose.yml Caddyfile stalwart-data snappymail-data caddy-data

if [ -n "${RCLONE_REMOTE}" ]; then
  echo ">>> Enviando para destino externo (${RCLONE_REMOTE})..."
  rclone copy "${BACKUP_LOCAL_DIR}/${ARQUIVO}" "${RCLONE_REMOTE}"
fi

echo ">>> Removendo backups locais com mais de ${RETENCAO_DIAS} dias..."
find "${BACKUP_LOCAL_DIR}" -name "backup-mail-*.tar.gz" -type f -mtime +"${RETENCAO_DIAS}" -delete

echo ">>> Backup concluído: ${BACKUP_LOCAL_DIR}/${ARQUIVO}"
```

**Agendamento automático no `cron` (diariamente às 03:00):**
```bash
(crontab -l 2>/dev/null; echo "0 3 * * * /opt/mail/backup_externo.sh >> /var/log/backup_mail.log 2>&1") | crontab -
```

---

## 10. Checklist de Validação Pós-Instalação

- [ ] VM com IP público `/32` dedicado e **DNS Reverso (PTR)** resolvendo para `mail.seudominio.com.br`.
- [ ] Portas `25`, `465`, `587`, `993`, `80` e `443` abertas e testadas externamente.
- [ ] Portas `22`, `8080` e `9090` bloqueadas para a internet aberta e acessíveis apenas pela VPN/rede interna.
- [ ] Registros `A`, `MX`, `SPF`, `DKIM` e `DMARC` propagados no DNS.
- [ ] As 5 contas administrativas criadas no Stalwart + `postmaster@` e `abuse@`.
- [ ] Aliases personalizados criados (ex.: `suporte@`, `financeiro@`, `noc@`).
- [ ] SnappyMail configurado apontando para `stalwart` (`993/SSL` e `465/SSL` ou `587/STARTTLS`).
- [ ] Teste de envio e recebimento real (Gmail/Outlook) + validação de nota no **mail-tester.com** (próxima de `10/10`).
- [ ] Snapshot/backup periódico da VM configurado no **Proxmox** + `backup_externo.sh` agendado no `cron`.