# Arquitetura e Implantação: Servidor de E-mail Corporativo — G2 Telecom

Documento técnico para implantação de um servidor de e-mail self-hosted enxuto e seguro, de instalação rápida e preparado para crescimento e automações futuras.

> **Revisão de 17/12/2026.** Esta versão substitui a anterior, que está salva em `Roteiro Servidor de Email (original).md`. O que mudou e por quê está resumido no **Anexo A**, no fim do documento.
>
> **Atualizado em 18/12/2026**, depois da instalação real. O servidor entrou em produção, enviando e recebendo do Gmail sem cair no spam. As dúvidas e os problemas encontrados durante a instalação, com as soluções, estão na **seção 12 (Dúvidas frequentes e soluções)**.

---

## 0. Dados deste projeto

| Item | Valor |
| :--- | :--- |
| Domínio dos endereços de e-mail | `g2telecom.com.br` (ex.: `fulano@g2telecom.com.br`) |
| Nome do servidor (FQDN, MX, PTR, certificado) | `mail.g2telecom.com.br` |
| Webmail | `https://mail.g2telecom.com.br` |
| Painel do Stalwart | `https://mail.g2telecom.com.br:8443/admin` (só da rede administrativa) |
| Cockpit | `https://mail.g2telecom.com.br:9090` (só da rede administrativa) |
| IP público da VM | `45.235.87.114` |
| Rede administrativa (`ADMIN_SUBNET`) | `45.235.84.0/22` |
| Uso inicial | Somente webmail, 5 contas |
| Backup externo | Preparado para Google Drive (via `rclone`), ainda desativado |
| DNS direto e reverso | Cloudflare: zona `g2telecom.com.br` e zona reversa `87.235.45.in-addr.arpa` (seção 6) |
| Situação | **Em produção desde 18/12/2026** |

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
Let's Encrypt ──► Caddy (porta 80/443) emite e renova o certificado de mail.g2telecom.com.br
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
* **Hostname no instalador:** `mail`, domínio `g2telecom.com.br`. O FQDN fica `mail.g2telecom.com.br`.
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

### A. Painel do Stalwart (WebUI) — `https://mail.g2telecom.com.br:8443/admin`
* **Primeiro acesso (assistente de instalação):** na primeira subida, o Stalwart entra em *bootstrap mode*. Ele cria um usuário `admin` temporário e mostra a senha **uma única vez** nos logs (ver seção 8, passo 6).
  * **Faça o assistente pelo túnel SSH**, não pela `8443` (ver 12.3):
    ```bash
    ssh -L 8080:127.0.0.1:8080 root@45.235.87.114
    ```
    Com o túnel aberto, acesse `http://localhost:8080/admin` no seu PC.
  * Opções usadas neste servidor:

    | Opção | Valor |
    | :--- | :--- |
    | Hostname | `mail.g2telecom.com.br` |
    | Domínio | `g2telecom.com.br` |
    | ACME (certificado próprio) | **desligado** (o certificado vem do Caddy) |
    | DKIM | **ligado** |
    | Armazenamento | padrão (RocksDB embutido) |
    | Diretório | interno |
    | Logs | Console, com ANSI desligado |
    | DNS | manual (publicado à mão na Cloudflare) |
    | Publicar MX | desligado |
* **Domínios e DNS:** o Stalwart gera a chave **DKIM** e mostra os registros DNS recomendados para copiar no seu DNS (seção 6).
* **Contas, aliases e grupos:**
  * Cada pessoa é uma **Conta de usuário** (*User account*), com nome, senha e cota. **Não** use "Conta de grupo" para pessoas.
  * Papel (*role*): **User** para a equipe. **Administrador** só para quem gerencia o servidor, porque esse papel também permite abrir a caixa de qualquer usuário (ver 12.10).
  * **`postmaster@`** e **`abuse@`** são obrigatórios para qualquer servidor de e-mail. Aqui são **grupos** com uma ou duas pessoas responsáveis como membros. As demais contas **não** entram nesses grupos (ver 12.9).
  * Aliases como `noc@`, `financeiro@`, `suporte@` e `comercial@`, entregando na caixa desejada, além de listas de distribuição.
* **Permissões e segurança:** bloqueio de conta, política de senha, limite de envio por hora/dia e regras de antispam.
* **Filas e métricas:** e-mails recebidos e enviados, fila pendente, erros de entrega e logs.
* **Certificado TLS:** cadastre um certificado lido de **arquivo**:
  * certificado: tipo **"Text value read from file"**, caminho `/etc/stalwart/tls/fullchain.pem`
  * chave privada: tipo **"Secret read from file"**, caminho `/etc/stalwart/tls/privkey.pem`

  Os arquivos são mantidos pelo `sincronizar_certificado.sh`. **Não** ative o ACME do próprio Stalwart.

### B. Cockpit — `https://mail.g2telecom.com.br:9090`
* **Dashboard:** CPU, RAM, disco e rede em tempo real.
* **Firewall (`firewalld`):** inspeção e edição das regras das portas `22` e `9090`. As portas do Docker não aparecem aqui (ver seção 4).
* **Armazenamento, serviços, logs e terminal web.**
* **Rede:** a tela de rede só edita interfaces gerenciadas pelo **NetworkManager**. O Debian mínimo configura a rede pelo `/etc/network/interfaces`, e o Cockpit mostra essas interfaces como "não gerenciadas". Para editar IP e rotas pelo Cockpit, migre a interface para o NetworkManager **usando o console do Proxmox**, nunca por SSH: um erro derruba o acesso remoto.

### C. Webmail (SnappyMail) — `https://mail.g2telecom.com.br`
* Interface leve e responsiva (desktop e celular): leitura, resposta, pastas, busca e anexos. Aceita várias contas no mesmo login.
* **Painel admin do SnappyMail:** `https://mail.g2telecom.com.br/?admin`. Só abre da rede admin; o Caddy devolve `403` para o resto. A senha inicial fica em:
  ```bash
  cat /opt/mail/snappymail-data/_data_/_default_/admin_password.txt
  ```
  O usuário é só **`admin`**, sem `@domínio` (ver 12.7). Troque essa senha no primeiro acesso. Depois, em **Domains**, adicione `g2telecom.com.br` com:
  * **IMAP:** `mail.g2telecom.com.br`, porta `993`, **SSL/TLS**
  * **SMTP:** `mail.g2telecom.com.br`, porta `465`, **SSL/TLS**, com autenticação ligada
  * **Sieve:** desligado por enquanto
  * **"Usar login curto" (Use short login):** **desmarcado** no IMAP e no SMTP. Marcado, o webmail manda só o nome antes do `@` e o Stalwart recusa o login ("AUTHENTICATIONFAILED") quando há contas com o mesmo nome em domínios diferentes.

  Dentro do Docker, esse nome aponta direto para o container do Stalwart (alias de rede no `docker-compose.yml`). A conexão não sai para a internet, e o certificado bate com o nome.
* Em **Config**, ajuste o tamanho máximo de anexo (ex.: 25 MB), compatível com o limite de mensagem do Stalwart.

---

## 6. Registros de DNS (Entregabilidade)

Configure no DNS autoritativo de `g2telecom.com.br` **antes** de rodar o `instalar.sh`. O Caddy precisa do registro `A` para emitir o certificado.

| Tipo | Nome | Valor | Obs. |
| :--- | :--- | :--- | :--- |
| `A` | `mail.g2telecom.com.br` | `45.235.87.114` | Servidor de e-mail e webmail |
| `MX` | `g2telecom.com.br` | `mail.g2telecom.com.br` | Prioridade `10` |
| `PTR` | `114.87.235.45.in-addr.arpa` | `mail.g2telecom.com.br` | **DNS reverso**, na zona reversa do seu bloco |
| `TXT` | `g2telecom.com.br` | `v=spf1 mx -all` | SPF do domínio |
| `TXT` | `mail.g2telecom.com.br` | `v=spf1 a -all` | SPF do nome do servidor (usado no HELO) |
| `TXT` | `<seletor>._domainkey.g2telecom.com.br` | `v=DKIM1; k=...; p=...` | Copiar do painel do Stalwart. Ele pode gerar mais de um seletor (RSA e Ed25519): publique todos. |
| `TXT` | `_dmarc.g2telecom.com.br` | `v=DMARC1; p=none; rua=mailto:postmaster@g2telecom.com.br` | Comece em `p=none`. Depois de 2 a 4 semanas sem falhas nos relatórios, passe para `p=quarantine`. |
| `TXT` | `_smtp._tls.g2telecom.com.br` | `v=TLSRPTv1; rua=mailto:postmaster@g2telecom.com.br` | Opcional: relatórios de falha de TLS |
| `CAA` | `g2telecom.com.br` | `0 issue "letsencrypt.org"` | Opcional: só a Let's Encrypt pode emitir |

> **Como ficou em produção (Cloudflare):**
> * SPF do domínio: `v=spf1 ip4:45.235.87.114 ~all`. O `~all` foi escolhido no início, por ser mais tolerante; quando tudo estiver estável, dá para trocar por `-all`.
> * Nos registros `A` do `mail`, a nuvem fica **cinza** ("somente DNS"). Com o proxy da Cloudflare (nuvem laranja), SMTP e IMAP não funcionam.
> * **DKIM:** cole o valor **inteiro** (ver 12.6).
> * **PTR:** fica na zona reversa `87.235.45.in-addr.arpa`, também criada na Cloudflare, com o registro `114` → `mail.g2telecom.com.br`. No Registro.br, a delegação reversa de `45.235.87.0/24` aponta para os servidores DNS que a Cloudflare indicou para essa zona (aqui, `daphne` e `jerry.ns.cloudflare.com`). Ver 12.8.

> ⚠️ **SPF com `-all`:** se `g2telecom.com.br` já envia e-mail por outro serviço (formulário do site, sistema de cobrança, Google Workspace etc.), inclua esse serviço no SPF (ex.: `include:...`). Senão, esses e-mails vão ser rejeitados.

> ⚠️ **MX:** se `g2telecom.com.br` já recebe e-mail em outro lugar hoje, a troca do MX desvia todo o recebimento para cá. Crie as contas no Stalwart **antes** de trocar o MX.

> **Envios em massa no futuro (faturas, avisos para os 3.000 assinantes):** use um **subdomínio separado** (ex.: `avisos.g2telecom.com.br`) e, de preferência, um **relay externo** (Amazon SES, Brevo, Mailgun). Assim, marcações de spam não sujam a reputação do IP e do domínio dos e-mails da equipe.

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

1. **DNS:** crie pelo menos o registro `A` de `mail.g2telecom.com.br` apontando para `45.235.87.114`, e confira:
   ```bash
   dig +short mail.g2telecom.com.br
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
   > Se o container do Stalwart ficar reiniciando sem parar, veja 12.1 (tipo de CPU).
7. **Assistente do Stalwart:** abra o túnel SSH, acesse `http://localhost:8080/admin` e conclua o assistente (seção 5.A e 12.3). Depois disso, o painel passa a funcionar em `https://mail.g2telecom.com.br:8443/admin`.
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
# Instalação inicial do servidor de e-mail (Stalwart + SnappyMail + Caddy + Cockpit)
# Uso: sudo /opt/mail/instalar.sh
set -euo pipefail

# === VARIÁVEIS DO PROJETO ===
MAIL_HOST="mail.g2telecom.com.br"    # FQDN do servidor (webmail, MX, PTR, certificado)
MAIL_DOMAIN="g2telecom.com.br"           # Domínio dos endereços de e-mail
ACME_EMAIL="postmaster@g2telecom.com.br" # Avisos do Let's Encrypt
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
- [ ] **PTR** de `45.235.87.114` resolvendo para `mail.g2telecom.com.br`. Teste com `dig -x 45.235.87.114 +short`.
- [ ] IP fora de blacklists (MXToolbox Blacklist Check, Spamhaus).
- [ ] Porta 25 de **saída** liberada na borda. Teste na VM com `nc -vz gmail-smtp-in.l.google.com 25`.
- [ ] Portas `25`, `465`, `587`, `993`, `80` e `443` respondendo de fora da sua rede (ex.: 4G do celular).
- [ ] De fora da `ADMIN_SUBNET`, as portas `8443`, `/?admin` e `9090` dão `403` ou ficam inacessíveis, e a `22` não responde.
- [ ] Registros `A`, `MX`, `SPF` (domínio e host), `DKIM` e `DMARC` propagados.

**Stalwart**
- [ ] Assistente concluído e senha do `admin` trocada.
- [ ] Certificado de arquivo cadastrado. Teste com `openssl s_client -connect mail.g2telecom.com.br:993 -servername mail.g2telecom.com.br`: deve mostrar o certificado da Let's Encrypt.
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

Para liberar celular e Outlook, as portas já estão abertas. Basta configurar o cliente com `mail.g2telecom.com.br` (IMAP `993` SSL e SMTP `465` SSL). Se quiser, publique também os registros de configuração automática (`autoconfig`/`autodiscover`) nessa hora.

---

## 12. Dúvidas Frequentes e Soluções

Tudo o que gerou dúvida ou deu erro na instalação real de 17 e 18/12/2026, com a causa e a solução.

### 12.1 O container do Stalwart fica reiniciando sem parar
* **Sintoma:** `docker ps` mostra o Stalwart em *Restarting*, e `docker logs stalwart` mostra *"requires an x86-64-v2 compatible CPU"*.
* **Causa:** a VM foi criada com o tipo de CPU padrão do Proxmox (`kvm64`), que não tem as instruções exigidas pelo Stalwart 1.x.
* **Solução:** no Proxmox, em **VM → Hardware → Processors**, mude o tipo para **`host`**. Depois **desligue e ligue** a VM (*Shutdown* + *Start*). Um simples *reboot* de dentro da VM não aplica a mudança.
* Também confira o dono das pastas: a imagem roda com o usuário de uid/gid `2000`. O `instalar.sh` já faz isso: `chown -R 2000:2000 /opt/mail/stalwart-etc /opt/mail/stalwart-data`.

### 12.2 "sudo: não foi possível resolver máquina" e `apt` sem DNS
* **Causa:** depois de trocar o hostname, o `/etc/hosts` ficou com o nome antigo, e o `/etc/resolv.conf` sem servidor DNS válido.
* **Solução:** o `instalar.sh` corrige o `/etc/hosts` sozinho. Se o `apt` não resolver nomes, confira se o `/etc/resolv.conf` tem um `nameserver` que funcione.

### 12.3 Assistente e login no painel
* **"Não foi possível verificar os dados de registro do aplicativo"** durante o assistente, pela `8443`:
  * Faça o assistente pelo **túnel SSH**: `ssh -L 8080:127.0.0.1:8080 root@45.235.87.114`, e depois acesse `http://localhost:8080/admin`.
* **"O aplicativo não está registrado neste servidor"** ao entrar pela `8443` depois do assistente:
  * O login do painel usa OAuth e só funciona no endereço público informado ao Stalwart.
  * O `docker-compose.yml` já define `STALWART_PUBLIC_URL=https://mail.g2telecom.com.br:8443`. Se mudar o nome do servidor, mude também aqui e rode `docker compose up -d stalwart`.
* **Senha inicial:** muda a cada reinício até o assistente terminar. Só vale a última que aparecer em `docker logs stalwart 2>&1 | grep -A8 'bootstrap mode'`.
* **Nunca** mostre a senha permanente do admin em prints ou mensagens. Se vazar, troque a senha ou desative a conta.

### 12.4 Avisos "No TLS certificates available"
* **Causa:** o certificado ainda não estava cadastrado no Stalwart.
* **Solução:**
  1. Rode o `sincronizar_certificado.sh`.
  2. Cadastre o certificado como "Text value read from file" e a chave como "Secret read from file" (seção 5.A).
* **Teste:**
  ```bash
  openssl s_client -connect mail.g2telecom.com.br:993 -servername mail.g2telecom.com.br </dev/null 2>/dev/null | openssl x509 -noout -subject -issuer -enddate
  ```
  Deve mostrar `CN = mail.g2telecom.com.br` e Let's Encrypt.

### 12.5 Quem renova o certificado? O backup recria o Caddy?
* **Quem renova é o Caddy**, sozinho, uns 30 dias antes de vencer.
* O `sincronizar_certificado.sh` só **copia** para o Stalwart o que o Caddy já tem e manda o Stalwart recarregar (HUP). Ele roda todo dia pelo cron.
* O `backup_externo.sh` para **só o Stalwart** por alguns segundos e não mexe no Caddy. Se o Caddy foi recriado, foi por algum `docker compose up`, o que não causa problema.
* Rodar os scripts na mão **não** os agenda. Para conferir o agendamento, use `crontab -l`: devem aparecer as duas linhas (seção 9.4).

### 12.6 DKIM cortado em 255 caracteres
* **Causa:** a chave RSA é maior que 255 caracteres. No arquivo de zona, ela aparece dividida em vários pedaços entre aspas, e só o primeiro pedaço foi copiado.
* **Solução:** na Cloudflare, cole o valor **inteiro** (`v=DKIM1; k=rsa; p=...`), juntando todos os pedaços, sem as aspas. A Cloudflare divide sozinha. O valor certo termina em `IDAQAB`.
* **Teste** (deve dar cerca de 400 caracteres):
  ```bash
  dig +short TXT v1-rsa-20261218._domainkey.g2telecom.com.br | tr -d '" ' | wc -c
  ```
* Publique os **dois** seletores, RSA e Ed25519.

### 12.7 SnappyMail
* **Login do painel admin (`/?admin`):** o usuário é só **`admin`**, sem `@g2telecom.com.br`. A senha inicial fica em `snappymail-data/_data_/_default_/admin_password.txt`.
* **"AUTHENTICATIONFAILED" no webmail com a senha certa:**
  * **Causa:** a opção **"Usar login curto"** estava marcada no domínio, e o SnappyMail mandava só `kallebe` em vez de `kallebe@g2telecom.com.br`.
  * **Solução:** desmarque a opção no IMAP e no SMTP.
  * **Teste sem o webmail:**
    ```bash
    curl -v --url imaps://mail.g2telecom.com.br/ --user 'fulano@g2telecom.com.br:SENHA'
    ```
    Se aparecer `LOGIN OK`, o problema está no SnappyMail, não no Stalwart.
* **Onde se criam as contas:** só no **Stalwart**. O SnappyMail não tem contas próprias; ele usa o login do Stalwart.

### 12.8 DNS reverso (PTR)
* **Quem controla o reverso:** o dono do bloco IP, pelo **Registro.br → Titularidade → Numeração → bloco `45.235.84.0/22` → Delegação reversa**.
* **Como foi feito:**
  1. Na Cloudflare, crie a zona `87.235.45.in-addr.arpa` e o registro `PTR` `114` → `mail.g2telecom.com.br`.
  2. No Registro.br, delegue `45.235.87.0/24` aos dois servidores DNS que a Cloudflare indicou para essa zona.
  3. Remova as delegações antigas que não respondiam (`ns1`/`ns2.g2telecom.com.br`, da antiga consultoria).
* **Mexer no reverso não derruba nada:** ele só traduz IP para nome. A internet dos assinantes e os outros serviços não dependem dele.
* **Demora:** o pedido passa por Registro.br → LACNIC → ARIN. A Cloudflare responde na hora, mas o resto da internet pode levar algumas horas. O Registro.br mostra a verificação da delegação como `ns aa` quando está correta.
* **Teste:**
  ```powershell
  Resolve-DnsName 45.235.87.114 -Type PTR -Server 8.8.8.8
  ```
  Ou no Linux: `dig -x 45.235.87.114 +short @8.8.8.8`. Deve responder `mail.g2telecom.com.br`. Também dá para testar pelo navegador em mxtoolbox.com/ReverseLookup.aspx.
* **Sem PTR, o Gmail recusa os e-mails** (erro `550 5.7.25`). Teste o envio só depois que o PTR aparecer no 8.8.8.8. O recebimento funciona sem PTR.
* Se não aparecer em um dia, abra um chamado no Registro.br informando que a delegação está válida mas não aparece na ARIN.

### 12.9 Os grupos `abuse@` e `postmaster@`
* São **obrigatórios** pelas normas de e-mail: outros provedores mandam para eles avisos de spam e problemas de entrega.
* Só precisam ter **uma ou duas pessoas responsáveis** como membros. Contas novas **não** entram nesses grupos.

### 12.10 Abrir a caixa de outro usuário (como no cPanel)
* O painel do Stalwart não tem botão para isso. O caminho é o **login de administrador em nome de outro usuário** (*impersonation*), que vem pronto no Stalwart 1.x.
* No webmail, entre com:
  * **E-mail:** `fulano@g2telecom.com.br%kallebe@g2telecom.com.br` (primeiro a caixa que quer abrir, depois o `%` e a sua conta de administrador)
  * **Senha:** a **sua** senha (a de quem está entrando)
* **Requisitos:**
  * sua conta precisa ter o papel **Administrador**, que inclui a permissão `impersonate`;
  * sua conta não pode ter **2FA**;
  * use a senha da conta, não uma "senha de aplicativo";
  * a conta de destino precisa estar ativa.
* O canto do SnappyMail mostra o login com o `%` como foi digitado. Isso é normal.
* **Cuidados:**
  * Use esse acesso **só para ler**. O remetente pode sair com o endereço do `%`.
  * Ao abrir as mensagens, elas ficam marcadas como lidas para o usuário. Apagar ou mover também muda a caixa dele de verdade.
  * Saia (menu do usuário → **Sair**) quando terminar.
  * Com isso, a senha do administrador abre qualquer caixa. Use uma senha forte e não a passe para ninguém.
* **LGPD:** acessar a caixa de um funcionário é aceitável quando o e-mail é corporativo e existe uma **política interna por escrito** avisando que a empresa pode acessar.
* Documentação: [stalw.art/docs/auth/authorization/administrator](https://stalw.art/docs/auth/authorization/administrator/).

### 12.11 O nome do servidor resolve para um IP antigo no meu PC
* **Causa:** cache de DNS do PC ou do provedor, logo depois de trocar o DNS do domínio.
* **Solução provisória:** edite o arquivo `hosts` como administrador. No Bloco de Notas, salve como "Todos os arquivos" para não virar `.txt`. Ou use o PowerShell como administrador:
  ```powershell
  Add-Content "$env:windir\System32\drivers\etc\hosts" "45.235.87.114 mail.g2telecom.com.br"
  ```
* **Depois que o DNS propagar, retire a linha:**
  ```powershell
  (Get-Content "$env:windir\System32\drivers\etc\hosts") | Where-Object { $_ -notmatch 'mail\.g2telecom\.com\.br' } | Set-Content "$env:windir\System32\drivers\etc\hosts"; ipconfig /flushdns
  ```

### 12.12 Por que Debian 13 e não Debian 12, "que é mais estável"?
O Debian 13 é a versão estável atual. O 12 saiu do suporte de segurança regular em 06/2026 e só recebe o LTS, com menos pacotes cobertos. Para um servidor novo exposto na internet, o 13 é a escolha mais segura. Este servidor foi instalado em Debian 12 e funciona, mas vale planejar a atualização.

### 12.13 Como testar a entrega
* **Receber:** mande do Gmail para uma conta do domínio.
* **Enviar:** mande do webmail para o Gmail. Lá, abra **⋮ → Mostrar original** e confira se **SPF**, **DKIM** e **DMARC** aparecem como **PASS**.
* **Nota geral:** use o **mail-tester.com**, com um e-mail de verdade (assunto e texto). O ideal é 9 ou 10.
* Em servidor novo, a primeira mensagem pode cair no spam. Marque como "Não é spam".

---

## Anexo A — O que mudou em relação à versão original

| # | Problema na versão original | Correção |
| :--- | :--- | :--- |
| 1 | **Painel do Stalwart exposto na internet:** o Docker ignora o firewalld nas portas publicadas, então a regra que restringia a `8080` não funcionava. | `8080` só em `127.0.0.1`; acesso externo pela `8443` do Caddy, com filtro `remote_ip`. |
| 2 | **SSH e Cockpit abertos para todos:** o Debian já libera os serviços `ssh` e `cockpit` na zona pública, e as rich rules só *somavam* permissões. | O script remove os serviços da zona pública antes de liberar a subnet admin. |
| 3 | **Conflito de certificado:** o Caddy ocupa as portas 80 e 443, então o ACME do Stalwart não conseguiria validar. | O Caddy emite um certificado único e o `sincronizar_certificado.sh` repassa ao Stalwart, com recarga via HUP. |
| 4 | **Imagem e caminhos antigos:** `stalwartlabs/mail-server:latest` e `/opt/stalwart-mail` são da série 0.x. A série 1.x usa outra imagem e outras pastas, e a documentação desaconselha a tag `latest`. | `stalwartlabs/stalwart:v1`, com `/etc/stalwart` e `/var/lib/stalwart`; `caddy:2`. |
| 5 | **Senha inicial:** `grep password` nos logs não encontra o bloco de bootstrap da 1.x. | `grep -A8 'bootstrap mode'`. |
| 6 | **SnappyMail com TLS quebrado:** `stalwart:993` não bate com o nome do certificado. | Alias de rede com o FQDN; o SnappyMail usa `mail.g2telecom.com.br`. |
| 7 | **`/?admin` do SnappyMail público.** | Bloqueado no Caddy fora da subnet admin. |
| 8 | **UFW e firewalld instalados juntos** (conflitam). | Só firewalld. |
| 9 | **Backup "a quente"** do banco embutido, com risco de arquivo corrompido. Além disso, o `atualizar.sh` seguia mesmo com o backup falhando. | O Stalwart para durante o `tar`; a atualização aborta se o backup falhar. |
| 10 | **Debian 12** já sem suporte de segurança regular. | Debian 13. |
| 11 | **DMARC já em `quarantine`, sem SPF do host, sem verificação de blacklist e porta 25 de saída.** | `p=none` no início; SPF do host; itens no checklist. |
| 12 | **`cockpit-networkmanager`** não edita a rede configurada pelo `/etc/network/interfaces`. | Removido da instalação; nota de como migrar pelo console do Proxmox. |
| 13 | **Hostname** da VM não configurado. | `hostnamectl set-hostname` no instalador. |

### Confirmado na instalação real (Stalwart 1.3.1)
* **Proxy do painel:** o `reverse_proxy stalwart:8080` funciona depois do assistente, desde que o `STALWART_PUBLIC_URL` esteja definido (ver 12.3).
* **Nomes das telas:** os nomes dos menus deste documento são os da versão 1.3.1. Podem mudar em versões futuras.
