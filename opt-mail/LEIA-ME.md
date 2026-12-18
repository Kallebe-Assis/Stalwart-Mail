# /opt/mail — arquivos prontos para a VM

Esta pasta é o conteúdo de `/opt/mail` na VM do servidor de e-mail. A explicação completa está em [`../Roteiro Servidor de Email.md`](../Roteiro%20Servidor%20de%20Email.md).

| Arquivo | Função |
| :--- | :--- |
| `instalar.sh` | Instala tudo e gera `.env`, `Caddyfile` e `docker-compose.yml` |
| `sincronizar_certificado.sh` | Copia o certificado do Caddy para o Stalwart e recarrega |
| `backup_externo.sh` | Backup consistente (e Google Drive, quando configurado) |
| `atualizar.sh` | Backup e atualização das imagens |
| `desinstalar.sh` | Remoção controlada |

O que já foi validado no Windows (sem VM):
* sintaxe dos scripts (`bash -n`) e finais de linha LF;
* `docker-compose.yml` gerado, conferido com `docker compose config`;
* `Caddyfile` gerado, conferido com `caddy validate`;
* filtros de IP: `/?admin` e o painel `:8443` dão `403` fora da subnet admin e `200` dentro.

## Antes de instalar

1. **DNS:** crie o registro `A` `mail.g2telecom.com.br` → `45.235.87.114`.
2. **Proxmox:** crie a VM Debian 13 (2 vCPU com tipo de CPU `host`, 2 GB, 50 GB VirtIO SCSI com `discard=on`), hostname `mail`, domínio `g2telecom.com.br` e IP `45.235.87.114`.
3. **Borda:** confirme que as portas `25`, `80`, `443`, `465`, `587`, `993` e `8443` chegam até a VM, e que a `25` de **saída** está liberada.
4. **Blacklists:** consulte o IP no MXToolbox (Blacklist Check) e na Spamhaus PBL.

## Instalação (a partir de um IP em 45.235.84.0/22)

No Windows, copie a pasta para a VM:

```powershell
scp -r "C:\Users\kalle\Desktop\PROJETOS\Stalwart\opt-mail" root@45.235.87.114:/opt/mail
```

Na VM:

```bash
chmod +x /opt/mail/*.sh
/opt/mail/instalar.sh
docker logs stalwart 2>&1 | grep -A8 'bootstrap mode'   # senha inicial do admin
```

Depois:
1. Faça o assistente do Stalwart pelo túnel SSH: rode `ssh -L 8080:127.0.0.1:8080 root@45.235.87.114` e acesse `http://localhost:8080/admin`. Depois disso, o painel fica em `https://mail.g2telecom.com.br:8443/admin`.
2. Rode `/opt/mail/sincronizar_certificado.sh` e cadastre o certificado do tipo arquivo:
   * `/etc/stalwart/tls/fullchain.pem`
   * `/etc/stalwart/tls/privkey.pem`
3. Crie as 5 contas, `postmaster@` e `abuse@`, e publique DKIM, SPF, DMARC e PTR (seção 6 do roteiro).
4. Configure o SnappyMail. A senha do admin está em `/opt/mail/snappymail-data/_data_/_default_/admin_password.txt`. Use IMAP `mail.g2telecom.com.br:993` SSL e SMTP `:465` SSL, com "login curto" **desmarcado** (o login do usuário admin do SnappyMail é só `admin`).
5. Agende o cron:
   ```bash
   ( crontab -l 2>/dev/null
     echo "0 3 * * * /opt/mail/backup_externo.sh >> /var/log/backup_mail.log 2>&1"
     echo "30 4 * * * /opt/mail/sincronizar_certificado.sh >> /var/log/cert_mail.log 2>&1"
   ) | crontab -
   ```
6. Siga o checklist da seção 10 do roteiro.

Problemas e dúvidas comuns estão na **seção 12** do roteiro: CPU `host`, login do painel, DKIM cortado, login curto do SnappyMail, PTR e acesso à caixa de outro usuário.

## Google Drive (quando quiser)

1. Rode `rclone config` e crie um remote `gdrive` do tipo `drive`.
2. Quando ele perguntar sobre o navegador, responda `n` e faça a autorização (`rclone authorize "drive"`) num PC com navegador.
3. Preencha `RCLONE_REMOTE="gdrive:Backups/servidor-email"` em `backup_externo.sh`.
