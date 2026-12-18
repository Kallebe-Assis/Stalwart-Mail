# Arquitetura e Implantação: Servidor de E-mail Corporativo — Origem Digital

Documento técnico para implantação de um servidor de e-mail self-hosted enxuto e seguro, de instalação rápida e preparado para crescimento e automações futuras.

> **Revisão de 17/12/2026.** Esta versão substitui a anterior, que está salva em `Roteiro Servidor de Email (original).md`. O que mudou e por quê está resumido no **Anexo A**, no fim do documento.

---

## 0. Dados deste projeto

| Item | Valor |
| :--- | :--- |
| Domínio dos endereços de e-mail | `origemdigital.com.br` (ex.: `fulano@origemdigital.com.br`) |
| Nome do servidor (FQDN, MX, PTR, certificado) | `mail-stalwart.origemdigital.com.br` |
| Webmail | `https://mail-stalwart.origemdigital.com.br` |
| Painel do Stalwart | `https://mail-stalwart.origemdigital.com.br:8443/admin` (só da rede administrativa) |
| Cockpit | `https://mail-stalwart.origemdigital.com.br:9090` (só da rede administrativa) |
| IP público da VM | `45.235.87.114` |
| Rede administrativa (`ADMIN_SUBNET`) | `45.235.84.0/22` |
| Uso inicial | Somente webmail, 5 contas |
| Backup externo | Preparado para Google Drive (via `rclone`), ainda desativado |

> ⚠️ **Sobre a `ADMIN_SUBNET`:** `45.235.84.0/22` é o bloco público do provedor. Se algum assinante recebe IP desse bloco (IP público fixo, links dedicados etc.), ele também consegue abrir as telas de login dos painéis. As senhas continuam protegendo, mas o ideal é restringir mais adiante, por exemplo à faixa da sua rede de gerência ou a uma VPN. Para mudar, basta trocar o valor no `.env` e rodar o passo de firewall de novo (seção 8).

---

## 1. Visão Geral, Ideia e Objetivo do Projeto

* **O que é:** um servidor de e-mail corporativo próprio, leve e moderno, formado por **Stalwart + SnappyMail + Caddy** em **Docker**, mais o **Cockpit** direto no sistema. Roda sobre **Debian 13** numa **VM KVM no Proxmox VE** do próprio provedor.
* **Cenário do provedor (ISP):**
  * Cerca de **3.000 assinantes** na base.
  * **5 pessoas na administração** usando as contas corporativas no dia a dia.
* **Escopo atual (Fase 1):**
  * Só e-mail corporativo: estável, rápido de implantar e com baixo consumo.
  * **Acesso somente por webmail.** Celular e Outlook ficam para depois. As portas `465`, `587` e `993` já ficam abertas, então dá para ligar quando quiser.
  * **Sem automações externas nesta etapa.**
  * Telas de gestão prontas para:
    * contas, aliases e grupos, permissões e cotas;
    * filas e DNS (DKIM/SPF/DMARC);
    * SSL, rede do Linux e firewall;
    * dashboard do servidor (CPU, RAM, disco e quantidade de e-mails).
* **Preparado para o futuro (Fase 2):**
  * Para integrar com ERP, sistema de chamados ou painel próprio, o **Stalwart** já tem **API nativa e JMAP** (JSON sobre HTTP/WebSocket). Não vai ser preciso trocar de servidor. Para isso, basta publicar as rotas `/jmap` e `/.well-known/jmap` no Caddy (seção 11).
  * Não vale criar um webmail do zero. Segurança (XSS), HTML quebrado, anexos MIME e sincronização são problemas difíceis. A recomendação é manter o **SnappyMail** para a equipe e gastar o tempo de desenvolvimento nas automações via API/JMAP.

---

## 2. Stack Tecnológica e Responsabilidade de Cada Camada

| Componente | Tecnologia | Papel no ambiente |
| :--- | :--- | :--- |
| **Virtualização** | Proxmox VE (VM KVM) | Isolamento, snapshots e backups consistentes da VM. |
| **Sistema operacional** | **Debian 13 (Trixie)** | Versão estável atual. O Debian 12 já saiu do suporte de segurança regular em 06/2026 e hoje só recebe o LTS. |
| **Servidor de e-mail** | `stalwartlabs/stalwart:v1` (Rust) | Recebe, armazena, envia e autentica e-mails. Gerencia domínios, contas, aliases, cotas, antispam, filas e DKIM. Tem painel web próprio (WebUI). |
| **Webmail** | `djmaze/snappymail` | Interface web leve, sem banco de dados externo, para as 5 pessoas. |
| **Proxy reverso e SSL** | `caddy:2` | Publica o webmail (`443`) e o painel do Stalwart (`8443`, com filtro de IP). Emite e renova o certificado Let's Encrypt, que o Stalwart também usa. |
| **Painel do sistema operacional** | **Cockpit** + `firewalld` | CPU, RAM, disco, rede, logs, serviços, terminal web e firewall. |
| **Orquestração** | Docker + Docker Compose | Implantação em minutos, isolamento e atualização simples. |

### Como o certificado funciona (um só certificado para tudo)

```text
Let's Encrypt ──► Caddy (porta 80/443) emite e renova o certificado de mail-stalwart.origemdigital.com.br
                     │
                     └─► sincronizar_certificado.sh (cron diário) copia para /opt/mail/stalwart-etc/tls/
                              │
                              └─► Stalwart usa esse arquivo em SMTP (465/587/25) e IMAP (993)
                                  e recarrega sozinho quando ele muda (sinal HUP)
```

O Stalwart **não** emite certificado próprio. As portas 80 e 443 são do Caddy, então o ACME do Stalwart entraria em conflito com ele.

---

## 3. Infraestrutura no Proxmox VE

* **Tipo de virtualização:** **VM dedicada (KVM)**. Não use LXC, para evitar problemas de Docker, `nesting`, rede e firewall.
* **Sistema operacional:** **Debian 13 (Trixie)**, instalação mínima, sem interface gráfica. No instalador marque só "servidor SSH" e "utilitários padrão do sistema".
* **Hostname no instalador:** `mail-stalwart`, domínio `origemdigital.com.br`. O FQDN fica `mail-stalwart.origemdigital.com.br`.
* **Tipo de CPU: `host`** (ou `x86-64-v2-AES` em cluster com CPUs diferentes). O Stalwart 1.x exige CPU x86-64-v2; com o tipo antigo `kvm64` ele não inicia ("requires an x86-64-v2 compatible CPU").
* **Dimensionamento:**
  * **vCPU:** `2`. Com 1 vCPU funciona, mas o antispam e a indexação de busca deixam picos lentos. O custo de 2 é praticamente zero.
  * **RAM:** `2 GB`. Atende as 5 contas com folga.
  * **Disco:** `50 GB` (VirtIO SCSI, SSD/NVMe, `discard=on`). Pode crescer depois, conforme a retenção das caixas.
* **Rede:**
  * IP fixo **`45.235.87.114`** exclusivo da VM, com máscara e gateway do bloco `/22`. **Nunca** atrás de CGNAT, e nunca compartilhado com tráfego de assinantes.
  * Antes de tudo, consulte o IP em listas de bloqueio (ex.: MXToolbox → *Blacklist Check*, e a **Spamhaus PBL**). Blocos de ISP costumam constar como "IP de cliente residencial/dinâmico". Se aparecer, peça a remoção no site da lista; para a PBL, o próprio dono do bloco pede.

---

## 4. Mapa de Portas e Política de Firewall

| Porta | Serviço | Quem acessa | Quem bloqueia | Finalidade |
| :--- | :--- | :--- | :--- | :--- |
| `25/TCP` | Stalwart (SMTP) | Internet | — | Troca de e-mail com outros servidores |
| `465/TCP` | Stalwart (SMTPS) | Internet | — | Envio autenticado (celular/Outlook no futuro, e o próprio webmail) |
| `587/TCP` | Stalwart (Submission) | Internet | — | Envio autenticado com STARTTLS |
| `993/TCP` | Stalwart (IMAPS) | Internet | — | Leitura (webmail e clientes futuros) |
| `80/TCP` | Caddy | Internet | — | Validação do Let's Encrypt e redirecionamento para HTTPS |
| `443/TCP` | Caddy → SnappyMail | Internet | Caddy bloqueia o `/?admin` fora da rede admin | Webmail |
| `8443/TCP` | Caddy → Stalwart WebUI | Rede admin | **Caddy** (filtro `remote_ip`) | Painel do Stalwart |
| `9090/TCP` | Cockpit | Rede admin | **firewalld** | Painel do Linux |
| `22/TCP` | SSH | Rede admin | **firewalld** | Terminal |
| `8080/TCP` | Stalwart HTTP | Só a própria VM (`127.0.0.1`) | Docker (escuta só em loopback) | Emergência via túnel SSH |

> **Por que o filtro do painel do Stalwart fica no Caddy, e não no firewalld?** O Docker cria as próprias regras de iptables para as portas que publica e passa **por cima** do firewalld. Uma regra do firewalld restringindo a `8080`, como na versão anterior, **não teria efeito**, e o painel ficaria aberto para a internet. Por isso:
> * a `8080` do Stalwart só escuta em `127.0.0.1`;
> * o acesso de fora entra pela `8443` do Caddy, que recusa com `403` quem estiver fora da `ADMIN_SUBNET`.
>
> SSH e Cockpit não rodam em Docker, então o firewalld funciona normalmente para eles.

> **Regra de ouro:** a **porta `25/TCP` precisa estar liberada na entrada e na saída** no roteador de borda do provedor, inclusive em ACLs anti-spam que costumam bloquear a 25 de saída dos blocos de clientes.

---

## 5. Telas de Configuração

### A. Painel do Stalwart (WebUI) — `https://mail-stalwart.origemdigital.com.br:8443/admin`
* **Primeiro acesso (assistente de instalação):** na primeira subida, o Stalwart entra em *bootstrap mode*. Ele cria um usuário `admin` temporário e mostra a senha **uma única vez** nos logs (ver seção 8, passo 6). No assistente, informe:
  * hostname `mail-stalwart.origemdigital.com.br`;
  * domínio `origemdigital.com.br`;
  * armazenamento padrão (embutido, RocksDB).
* **Domínios e DNS:** o Stalwart gera a chave **DKIM** e mostra os registros DNS recomendados para copiar no seu DNS (seção 6).
* **Contas, aliases e grupos:**
  * As **5 caixas**, com nome, senha e cota.
  * As caixas obrigatórias **`postmaster@`** e **`abuse@`**, como alias para alguém da equipe.
  * Aliases como `noc@`, `financeiro@`, `suporte@` e `comercial@`, entregando na caixa desejada, além de listas de distribuição.
* **Permissões e segurança:** bloqueio de conta, política de senha, limite de envio por hora/dia e regras de antispam.
* **Filas e métricas:** e-mails recebidos e enviados, fila pendente, erros de entrega e logs.
* **Certificado TLS:** cadastre um certificado do tipo **arquivo** (*File*):
  * certificado: `/etc/stalwart/tls/fullchain.pem`
  * chave privada: `/etc/stalwart/tls/privkey.pem`

  Os arquivos são mantidos pelo `sincronizar_certificado.sh`. **Não** ative o ACME do próprio Stalwart.

### B. Cockpit — `https://mail-stalwart.origemdigital.com.br:9090`
* **Dashboard:** CPU, RAM, disco e rede em tempo real.
* **Firewall (`firewalld`):** inspeção e edição das regras das portas `22` e `9090`. As portas do Docker não aparecem aqui (ver seção 4).
* **Armazenamento, serviços, logs e terminal web.**
* **Rede:** a tela de rede só edita interfaces gerenciadas pelo **NetworkManager**. O Debian mínimo configura a rede pelo `/etc/network/interfaces`, e o Cockpit mostra essas interfaces como "não gerenciadas". Para editar IP e rotas pelo Cockpit, migre a interface para o NetworkManager **usando o console do Proxmox**, nunca por SSH: um erro derruba o acesso remoto.

### C. Webmail (SnappyMail) — `https://mail-stalwart.origemdigital.com.br`
* Interface leve e responsiva (desktop e celular): leitura, resposta, pastas, busca e anexos. Aceita várias contas no mesmo login.
* **Painel admin do SnappyMail:** `https://mail-stalwart.origemdigital.com.br/?admin`. Só abre da rede admin; o Caddy devolve `403` para o resto. A senha inicial fica em:
  ```bash
  cat /opt/mail/snappymail-data/_data_/_default_/admin_password.txt
  ```
  Troque essa senha no primeiro acesso. Depois, em **Domains**, adicione `origemdigital.com.br` com:
  * **IMAP:** `mail-stalwart.origemdigital.com.br`, porta `993`, **SSL/TLS**
  * **SMTP:** `mail-stalwart.origemdigital.com.br`, porta `465`, **SSL/TLS**, com autenticação ligada
  * **Sieve:** desligado por enquanto

  Dentro do Docker, esse nome aponta direto para o container do Stalwart (alias de rede no `docker-compose.yml`). A conexão não sai para a internet, e o certificado bate com o nome.
* Em **Config**, ajuste o tamanho máximo de anexo (ex.: 25 MB), compatível com o limite de mensagem do Stalwart.

---

## 6. Registros de DNS (Entregabilidade)

Configure no DNS autoritativo de `origemdigital.com.br` **antes** de rodar o `instalar.sh`. O Caddy precisa do registro `A` para emitir o certificado.

| Tipo | Nome | Valor | Obs. |
| :--- | :--- | :--- | :--- |
| `A` | `mail-stalwart.origemdigital.com.br` | `45.235.87.114` | Servidor de e-mail e webmail |
| `MX` | `origemdigital.com.br` | `mail-stalwart.origemdigital.com.br` | Prioridade `10` |
| `PTR` | `114.87.235.45.in-addr.arpa` | `mail-stalwart.origemdigital.com.br` | **DNS reverso**, na zona reversa do seu bloco |
| `TXT` | `origemdigital.com.br` | `v=spf1 mx -all` | SPF do domínio |
| `TXT` | `mail-stalwart.origemdigital.com.br` | `v=spf1 a -all` | SPF do nome do servidor (usado no HELO) |
| `TXT` | `<seletor>._domainkey.origemdigital.com.br` | `v=DKIM1; k=...; p=...` | Copiar do painel do Stalwart. Ele pode gerar mais de um seletor (RSA e Ed25519): publique todos. |
| `TXT` | `_dmarc.origemdigital.com.br` | `v=DMARC1; p=none; rua=mailto:postmaster@origemdigital.com.br` | Comece em `p=none`. Depois de 2 a 4 semanas sem falhas nos relatórios, passe para `p=quarantine`. |
| `TXT` | `_smtp._tls.origemdigital.com.br` | `v=TLSRPTv1; rua=mailto:postmaster@origemdigital.com.br` | Opcional: relatórios de falha de TLS |
| `CAA` | `origemdigital.com.br` | `0 issue "letsencrypt.org"` | Opcional: só a Let's Encrypt pode emitir |

> ⚠️ **SPF com `-all`:** se `origemdigital.com.br` já envia e-mail por outro serviço (formulário do site, sistema de cobrança, Google Workspace etc.), inclua esse serviço no SPF (ex.: `include:...`). Senão, esses e-mails vão ser rejeitados.

> ⚠️ **MX:** se `origemdigital.com.br` já recebe e-mail em outro lugar hoje, a troca do MX desvia todo o recebimento para cá. Crie as contas no Stalwart **antes** de trocar o MX.

> **Envios em massa no futuro (faturas, avisos para os 3.000 assinantes):** use um **subdomínio separado** (ex.: `avisos.origemdigital.com.br`) e, de preferência, um **relay externo** (Amazon SES, Brevo, Mailgun). Assim, marcações de spam não sujam a reputação do IP e do domínio dos e-mails da equipe.

---

## 7. Estrutura de Diretórios na VM

```text
/opt/mail/
├── .env                          # Variáveis do projeto (domínio, IP, subnet admin, versões)
├── docker-compose.yml            # Stalwart, SnappyMail e Caddy
├── Caddyfile                     # Webmail (443), painel do Stalwart (8443) e filtros de IP
├── stalwart-etc/                 # Configuração do Stalwart (config.json) — /etc/stalwart
│   └── tls/                      # Certificado copiado do Caddy (fullchain.pem / privkey.pem)
├── stalwart-data/                # Banco embutido e caixas de e-mail — /var/lib/stalwart
├── snappymail-data/              # Configurações e temas do webmail
├── caddy-data/                   # Certificados Let's Encrypt do Caddy
├── caddy-config/                 # Cache de configuração do Caddy
├── instalar.sh                   # Instalação inicial completa
├── atualizar.sh                  # Atualização segura com backup prévio
├── desinstalar.sh                # Remoção controlada
├── backup_externo.sh             # Backup consistente + envio opcional ao Google Drive
└── sincronizar_certificado.sh    # Copia o certificado do Caddy para o Stalwart e recarrega
```

---

## 8. Instalação Passo a Passo

1. **DNS:** crie pelo menos o registro `A` de `mail-stalwart.origemdigital.com.br` apontando para `45.235.87.114`, e confira:
   ```bash
   dig +short mail-stalwart.origemdigital.com.br
   ```
2. **VM:** suba a VM **Debian 13** no Proxmox (2 vCPU com tipo de CPU `host`, 2 GB, 50 GB) com o IP `45.235.87.114`. Confira se as portas 25 e 80 estão liberadas na borda.
3. **Arquivos:** crie `/opt/mail` e salve os scripts da seção 9.
4. **Variáveis:** revise as variáveis no topo do `instalar.sh` (já preenchidas com os dados deste projeto).
5. **Execute:**
   ```bash
   chmod +x /opt/mail/*.sh
   sudo /opt/mail/instalar.sh
   ```
   > ⚠️ O script remove o SSH e o Cockpit da zona pública do firewall e libera só a `ADMIN_SUBNET`. **Rode a partir de um IP dentro de `45.235.84.0/22`**, ou tenha o console do Proxmox aberto, para não perder o acesso.
6. **Senha inicial do Stalwart** (só a última que aparecer vale; ela muda a cada reinício até concluir o assistente):
   ```bash
   docker logs stalwart 2>&1 | grep -A8 'bootstrap mode'
   ```
7. **Assistente do Stalwart:** acesse `https://mail-stalwart.origemdigital.com.br:8443/admin` e conclua o assistente (seção 5.A).
8. **Certificado:** rode `/opt/mail/sincronizar_certificado.sh` e cadastre o certificado do tipo arquivo no painel (seção 5.A).
9. **Configuração inicial:**
   * crie as contas e aliases;
   * publique DKIM, SPF e DMARC;
   * configure o SnappyMail (seção 5.C).
10. **Backup:** agende o backup e a sincronização do certificado no `cron` (seção 9.4) e rode o checklist (seção 10).

---

## 9. Scripts de Automação e Manutenção

### 9.1 `instalar.sh`
```bash
#!/usr/bin/env bash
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

echo ">>> [1/7] Atualizando sistema e instalando pacotes base..."
apt update && apt upgrade -y
apt install -y curl ca-certificates gnupg tar rclone dnsutils \
               firewalld cockpit cockpit-storaged

echo ">>> [2/7] Instalando Docker e Docker Compose..."
if ! command -v docker >/dev/null 2>&1; then
  curl -fsSL https://get.docker.com | sh
fi
systemctl enable --now docker

echo ">>> [3/7] Criando estrutura em ${MAIL_DIR}..."
mkdir -p "${MAIL_DIR}"/{stalwart-etc/tls,stalwart-data,snappymail-data,caddy-data,caddy-config}
cd "${MAIL_DIR}"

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
```

### 9.2 `sincronizar_certificado.sh`
Copia o certificado que o Caddy mantém para a pasta do Stalwart. Quando ele muda (renovação a cada ~60 dias), manda o Stalwart recarregar sem derrubar conexões.

```bash
#!/usr/bin/env bash
set -euo pipefail

MAIL_DIR="/opt/mail"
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
```

### 9.3 `atualizar.sh`
```bash
#!/usr/bin/env bash
set -euo pipefail

MAIL_DIR="/opt/mail"
cd "${MAIL_DIR}"

echo ">>> Versão atual do Stalwart:"
docker image inspect stalwartlabs/stalwart --format '{{index .RepoTags 0}} {{.Created}}' 2>/dev/null || true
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
```

### 9.4 `backup_externo.sh`
O backup para o Stalwart por alguns segundos enquanto compacta. Copiar o banco embutido (RocksDB) com o servidor rodando pode gerar um backup **corrompido**. Servidores remetentes reenviam sozinhos o que chegar nesse intervalo, então nenhum e-mail se perde.

```bash
#!/usr/bin/env bash
set -euo pipefail

MAIL_DIR="/opt/mail"
BACKUP_LOCAL_DIR="/var/backups/mail"
DATA="$(date +%Y-%m-%d_%H-%M-%S)"
ARQUIVO="backup-mail-${DATA}.tar.gz"
RETENCAO_DIAS=7

# Destino externo no rclone. Vazio = só backup local.
# Para o Google Drive, depois de configurar (ver abaixo): RCLONE_REMOTE="gdrive:Backups/servidor-email"
RCLONE_REMOTE=""

mkdir -p "${BACKUP_LOCAL_DIR}"
chmod 700 "${BACKUP_LOCAL_DIR}"
cd "${MAIL_DIR}"

echo ">>> Parando o Stalwart para cópia consistente..."
docker compose stop stalwart
trap 'docker compose start stalwart >/dev/null' EXIT

tar -czf "${BACKUP_LOCAL_DIR}/${ARQUIVO}" -C "${MAIL_DIR}" \
  .env docker-compose.yml Caddyfile *.sh \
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
```

> 🔒 O arquivo de backup contém **todos os e-mails e a chave do certificado**. No Google Drive, considere usar um remote `crypt` do rclone por cima do `gdrive`, para criptografar antes de enviar.

**Ativando o Google Drive depois (quando quiser):**
1. Na VM, rode `rclone config` → `n` (novo) → nome `gdrive` → tipo `drive` → escopo `drive.file`.
2. Quando perguntar *"Use web browser to automatically authenticate?"*, responda **`n`**, porque a VM não tem navegador.
3. Num computador com navegador e rclone instalado, rode o comando `rclone authorize "drive" ...` que ele mostrar.
4. Cole o token gerado de volta na VM.
5. Teste com `rclone lsd gdrive:` e preencha `RCLONE_REMOTE` no script.

**Agendamento no `cron`:**
```bash
( crontab -l 2>/dev/null
  echo "0 3 * * * /opt/mail/backup_externo.sh >> /var/log/backup_mail.log 2>&1"
  echo "30 4 * * * /opt/mail/sincronizar_certificado.sh >> /var/log/cert_mail.log 2>&1"
) | crontab -
```

Além disso, ative o **backup agendado da VM no Proxmox** (vzdump, modo *snapshot*) para um storage fora do host.

### 9.5 `desinstalar.sh`
```bash
#!/usr/bin/env bash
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
  rm -rf "${MAIL_DIR}"/{stalwart-etc,stalwart-data,snappymail-data,caddy-data,caddy-config}
  echo ">>> Dados apagados. Backups em /var/backups/mail foram mantidos."
else
  echo ">>> Dados preservados em ${MAIL_DIR}."
fi
```

---

## 10. Checklist de Validação Pós-Instalação

**Rede e DNS**
- [ ] VM com IP `45.235.87.114` exclusivo (fora do CGNAT).
- [ ] **PTR** de `45.235.87.114` resolvendo para `mail-stalwart.origemdigital.com.br`. Teste com `dig -x 45.235.87.114 +short`.
- [ ] IP fora de blacklists (MXToolbox Blacklist Check, Spamhaus).
- [ ] Porta 25 de **saída** liberada na borda. Teste na VM com `nc -vz gmail-smtp-in.l.google.com 25`.
- [ ] Portas `25`, `465`, `587`, `993`, `80` e `443` respondendo de fora da sua rede (ex.: 4G do celular).
- [ ] De fora da `ADMIN_SUBNET`, as portas `8443`, `/?admin` e `9090` dão `403` ou ficam inacessíveis, e a `22` não responde.
- [ ] Registros `A`, `MX`, `SPF` (domínio e host), `DKIM` e `DMARC` propagados.

**Stalwart**
- [ ] Assistente concluído e senha do `admin` trocada.
- [ ] Certificado de arquivo cadastrado. Teste com `openssl s_client -connect mail-stalwart.origemdigital.com.br:993 -servername mail-stalwart.origemdigital.com.br`: deve mostrar o certificado da Let's Encrypt.
- [ ] As 5 contas criadas, além de `postmaster@` e `abuse@`.
- [ ] Aliases criados (`suporte@`, `financeiro@`, `noc@` etc.).

**Webmail**
- [ ] SnappyMail com senha de admin trocada e domínio configurado (`993` e `465` SSL).
- [ ] Login de cada uma das 5 contas funcionando.

**Entregabilidade e backup**
- [ ] Envio e recebimento real com Gmail e Outlook.
- [ ] Nota no **mail-tester.com** próxima de `10/10`.
- [ ] `backup_externo.sh` rodado manualmente uma vez, com o `.tar.gz` gerado e o Stalwart de volta no ar.
- [ ] Cron do backup e do certificado agendado (`crontab -l`).
- [ ] Backup agendado da VM no Proxmox.

---

## 11. Fase 2 — Liberar a API/JMAP (quando precisar)

Adicione no bloco `{$MAIL_HOST}` do `Caddyfile`, **antes** do `reverse_proxy snappymail:8888`:

```caddy
	@stalwart_api path /jmap* /.well-known/jmap /api/*
	reverse_proxy @stalwart_api stalwart:8080
```

Depois rode `docker compose restart caddy`. Para integrações de sistemas, prefira chaves de API ou senhas de aplicativo no Stalwart, com permissão mínima por integração.

Para liberar celular e Outlook, as portas já estão abertas. Basta configurar o cliente com `mail-stalwart.origemdigital.com.br` (IMAP `993` SSL e SMTP `465` SSL). Se quiser, publique também os registros de configuração automática (`autoconfig`/`autodiscover`) nessa hora.

---

## Anexo A — O que mudou em relação à versão original

| # | Problema na versão original | Correção |
| :--- | :--- | :--- |
| 1 | **Painel do Stalwart exposto na internet:** o Docker ignora o firewalld nas portas publicadas, então a regra que restringia a `8080` não funcionava. | `8080` só em `127.0.0.1`; acesso externo pela `8443` do Caddy, com filtro `remote_ip`. |
| 2 | **SSH e Cockpit abertos para todos:** o Debian já libera os serviços `ssh` e `cockpit` na zona pública, e as rich rules só *somavam* permissões. | O script remove os serviços da zona pública antes de liberar a subnet admin. |
| 3 | **Conflito de certificado:** o Caddy ocupa as portas 80 e 443, então o ACME do Stalwart não conseguiria validar. | O Caddy emite um certificado único e o `sincronizar_certificado.sh` repassa ao Stalwart, com recarga via HUP. |
| 4 | **Imagem e caminhos antigos:** `stalwartlabs/mail-server:latest` e `/opt/stalwart-mail` são da série 0.x. A série 1.x usa outra imagem e outras pastas, e a documentação desaconselha a tag `latest`. | `stalwartlabs/stalwart:v1`, com `/etc/stalwart` e `/var/lib/stalwart`; `caddy:2`. |
| 5 | **Senha inicial:** `grep password` nos logs não encontra o bloco de bootstrap da 1.x. | `grep -A8 'bootstrap mode'`. |
| 6 | **SnappyMail com TLS quebrado:** `stalwart:993` não bate com o nome do certificado. | Alias de rede com o FQDN; o SnappyMail usa `mail-stalwart.origemdigital.com.br`. |
| 7 | **`/?admin` do SnappyMail público.** | Bloqueado no Caddy fora da subnet admin. |
| 8 | **UFW e firewalld instalados juntos** (conflitam). | Só firewalld. |
| 9 | **Backup "a quente"** do banco embutido, com risco de arquivo corrompido. Além disso, o `atualizar.sh` seguia mesmo com o backup falhando. | O Stalwart para durante o `tar`; a atualização aborta se o backup falhar. |
| 10 | **Debian 12** já sem suporte de segurança regular. | Debian 13. |
| 11 | **DMARC já em `quarantine`, sem SPF do host, sem verificação de blacklist e porta 25 de saída.** | `p=none` no início; SPF do host; itens no checklist. |
| 12 | **`cockpit-networkmanager`** não edita a rede configurada pelo `/etc/network/interfaces`. | Removido da instalação; nota de como migrar pelo console do Proxmox. |
| 13 | **Hostname** da VM não configurado. | `hostnamectl set-hostname` no instalador. |

### Pontos a confirmar na primeira instalação
* **Proxy do painel:** o Stalwart 1.x usa a `8080` (HTTP) para o assistente. Se, depois do assistente, o painel só responder em HTTPS dentro do container, troque no Caddyfile o `reverse_proxy stalwart:8080` por:
  ```caddy
  reverse_proxy https://stalwart:443 {
  	transport http {
  		tls_insecure_skip_verify
  	}
  }
  ```
* **Nomes das telas:** os nomes exatos dos menus do Stalwart 1.x (certificado tipo *File*, DKIM, contas) podem variar entre versões menores. Os caminhos de arquivo deste documento seguem a documentação oficial de 12/2026.
