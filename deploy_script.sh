#!/bin/bash

# Script de Implantação Automatizada - Huawei MAC Finder
# Autor: Manus AI
# Versão: 1.0

set -e  # Parar execução em caso de erro

# Cores para output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Variáveis de configuração
APP_NAME="huawei-mac-finder"
APP_USER="huawei_mac_user"
APP_DIR="/var/www/huawei_mac_finder_web"
DOMAIN=""
EMAIL=""

# Função para logging
log() {
    echo -e "${GREEN}[$(date +'%Y-%m-%d %H:%M:%S')] $1${NC}"
}

error() {
    echo -e "${RED}[ERROR] $1${NC}"
    exit 1
}

warning() {
    echo -e "${YELLOW}[WARNING] $1${NC}"
}

info() {
    echo -e "${BLUE}[INFO] $1${NC}"
}

# Função para verificar se o script está sendo executado como root
check_root() {
    if [[ $EUID -ne 0 ]]; then
        error "Este script deve ser executado como root (use sudo)"
    fi
}

# Função para coletar informações do usuário
collect_info() {
    echo -e "${BLUE}=== Configuração da Implantação ===${NC}"
    
    read -p "Digite o domínio da aplicação (ex: exemplo.com): " DOMAIN
    if [[ -z "$DOMAIN" ]]; then
        error "Domínio é obrigatório"
    fi
    
    read -p "Digite seu email para o certificado SSL: " EMAIL
    if [[ -z "$EMAIL" ]]; then
        error "Email é obrigatório"
    fi
    
    echo
    info "Domínio: $DOMAIN"
    info "Email: $EMAIL"
    echo
    
    read -p "As informações estão corretas? (y/N): " confirm
    if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
        error "Implantação cancelada pelo usuário"
    fi
}

# Função para atualizar o sistema
update_system() {
    log "Atualizando sistema..."
    apt update && apt upgrade -y
    apt install -y python3-pip python3-venv nginx certbot python3-certbot-nginx fail2ban ufw htop curl
}

# Função para criar usuário da aplicação
create_app_user() {
    log "Criando usuário da aplicação..."
    if ! id "$APP_USER" &>/dev/null; then
        adduser --system --no-create-home "$APP_USER"
        log "Usuário $APP_USER criado"
    else
        info "Usuário $APP_USER já existe"
    fi
}

# Função para configurar diretórios
setup_directories() {
    log "Configurando diretórios..."
    
    # Criar diretórios necessários
    mkdir -p "$APP_DIR"
    mkdir -p /var/log/gunicorn
    mkdir -p /var/log/nginx
    mkdir -p /var/backups/huawei-mac-finder
    
    # Definir permissões
    chown -R "$APP_USER:$APP_USER" "$APP_DIR"
    chown -R "$APP_USER:$APP_USER" /var/log/gunicorn
}

# Função para instalar dependências Python
install_python_deps() {
    log "Instalando dependências Python..."
    
    cd "$APP_DIR"
    
    # Criar ambiente virtual se não existir
    if [[ ! -d "venv" ]]; then
        sudo -u "$APP_USER" python3 -m venv venv
    fi
    
    # Ativar ambiente virtual e instalar dependências
    sudo -u "$APP_USER" bash -c "source venv/bin/activate && pip install --upgrade pip"
    sudo -u "$APP_USER" bash -c "source venv/bin/activate && pip install gunicorn flask flask-talisman"
    
    # Gerar requirements.txt
    sudo -u "$APP_USER" bash -c "source venv/bin/activate && pip freeze > requirements.txt"
}

# Função para criar configuração do Gunicorn
create_gunicorn_config() {
    log "Criando configuração do Gunicorn..."
    
    cat > "$APP_DIR/gunicorn.conf.py" << EOF
# Configuração do Gunicorn para produção
bind = "127.0.0.1:8000"
workers = 3
worker_class = "sync"
worker_connections = 1000
max_requests = 1000
max_requests_jitter = 100
timeout = 30
keepalive = 2
user = "$APP_USER"
group = "$APP_USER"
tmp_upload_dir = None
errorlog = "/var/log/gunicorn/error.log"
accesslog = "/var/log/gunicorn/access.log"
loglevel = "info"
EOF
    
    chown "$APP_USER:$APP_USER" "$APP_DIR/gunicorn.conf.py"
}

# Função para criar serviço systemd
create_systemd_service() {
    log "Criando serviço systemd..."
    
    cat > "/etc/systemd/system/$APP_NAME.service" << EOF
[Unit]
Description=Huawei MAC Finder Web Application
After=network.target
Wants=network.target

[Service]
Type=exec
User=$APP_USER
Group=$APP_USER
WorkingDirectory=$APP_DIR
Environment=PATH=$APP_DIR/venv/bin
ExecStart=$APP_DIR/venv/bin/gunicorn --config gunicorn.conf.py src.main:app
ExecReload=/bin/kill -s HUP \$MAINPID
Restart=always
RestartSec=10
StandardOutput=journal
StandardError=journal
SyslogIdentifier=$APP_NAME

# Configurações de segurança
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true
ReadWritePaths=$APP_DIR /var/log/gunicorn
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
AmbientCapabilities=CAP_NET_BIND_SERVICE

# Configurações de recursos
LimitNOFILE=65536
LimitNPROC=4096

[Install]
WantedBy=multi-user.target
EOF
    
    systemctl daemon-reload
    systemctl enable "$APP_NAME.service"
}

# Função para configurar Nginx
configure_nginx() {
    log "Configurando Nginx..."
    
    # Remover configuração padrão
    rm -f /etc/nginx/sites-enabled/default
    
    # Criar configuração do site
    cat > "/etc/nginx/sites-available/$APP_NAME" << EOF
server {
    listen 80;
    server_name $DOMAIN www.$DOMAIN;
    
    # Configurações de segurança básicas
    server_tokens off;
    add_header X-Frame-Options DENY;
    add_header X-Content-Type-Options nosniff;
    add_header X-XSS-Protection "1; mode=block";
    
    # Configuração de logs
    access_log /var/log/nginx/${APP_NAME}_access.log;
    error_log /var/log/nginx/${APP_NAME}_error.log;
    
    # Configuração para arquivos estáticos
    location /static/ {
        alias $APP_DIR/src/static/;
        expires 1y;
        add_header Cache-Control "public, immutable";
    }
    
    # Configuração para favicon
    location /favicon.ico {
        alias $APP_DIR/src/static/favicon.ico;
        expires 1y;
        add_header Cache-Control "public, immutable";
    }
    
    # Proxy para a aplicação Flask
    location / {
        proxy_pass http://127.0.0.1:8000;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        
        # Configurações de timeout para operações Telnet
        proxy_connect_timeout 60s;
        proxy_send_timeout 60s;
        proxy_read_timeout 60s;
        
        # Configurações de buffer
        proxy_buffering on;
        proxy_buffer_size 4k;
        proxy_buffers 8 4k;
    }
    
    # Configuração para verificação de saúde
    location /health {
        access_log off;
        return 200 "healthy\n";
        add_header Content-Type text/plain;
    }
}
EOF
    
    # Ativar site
    ln -sf "/etc/nginx/sites-available/$APP_NAME" "/etc/nginx/sites-enabled/"
    
    # Testar configuração
    nginx -t
    systemctl reload nginx
}

# Função para configurar SSL
configure_ssl() {
    log "Configurando SSL com Let's Encrypt..."
    
    certbot --nginx -d "$DOMAIN" -d "www.$DOMAIN" --email "$EMAIL" --agree-tos --non-interactive
    
    # Configurar renovação automática
    (crontab -l 2>/dev/null; echo "0 12 * * * /usr/bin/certbot renew --quiet") | crontab -
}

# Função para configurar firewall
configure_firewall() {
    log "Configurando firewall..."
    
    ufw default deny incoming
    ufw default allow outgoing
    ufw allow ssh
    ufw allow 'Nginx Full'
    ufw --force enable
}

# Função para configurar Fail2Ban
configure_fail2ban() {
    log "Configurando Fail2Ban..."
    
    cat > /etc/fail2ban/jail.local << EOF
[DEFAULT]
bantime = 3600
findtime = 600
maxretry = 5
backend = systemd

[nginx-http-auth]
enabled = true
port = http,https
logpath = /var/log/nginx/${APP_NAME}_error.log

[nginx-limit-req]
enabled = true
port = http,https
logpath = /var/log/nginx/${APP_NAME}_error.log
maxretry = 10

[sshd]
enabled = true
port = ssh
logpath = /var/log/auth.log
maxretry = 3
EOF
    
    systemctl restart fail2ban
    systemctl enable fail2ban
}

# Função para criar scripts de manutenção
create_maintenance_scripts() {
    log "Criando scripts de manutenção..."
    
    # Script de verificação de saúde
    cat > /usr/local/bin/check-$APP_NAME.sh << EOF
#!/bin/bash
URL="http://localhost/health"
EXPECTED_RESPONSE="healthy"

response=\$(curl -s "\$URL" 2>/dev/null)

if [ "\$response" = "\$EXPECTED_RESPONSE" ]; then
    echo "\$(date): Aplicação está saudável"
    exit 0
else
    echo "\$(date): Aplicação não está respondendo corretamente. Resposta: \$response"
    exit 1
fi
EOF
    
    chmod +x /usr/local/bin/check-$APP_NAME.sh
    
    # Script de backup
    cat > /usr/local/bin/backup-$APP_NAME.sh << EOF
#!/bin/bash
BACKUP_DIR="/var/backups/huawei-mac-finder"
APP_DIR="$APP_DIR"
DATE=\$(date +%Y%m%d_%H%M%S)

mkdir -p "\$BACKUP_DIR"

# Backup da aplicação
tar -czf "\$BACKUP_DIR/app_backup_\$DATE.tar.gz" -C "\$APP_DIR" .

# Backup dos logs
tar -czf "\$BACKUP_DIR/logs_backup_\$DATE.tar.gz" /var/log/nginx/${APP_NAME}_* /var/log/gunicorn/

# Manter apenas os últimos 7 backups
find "\$BACKUP_DIR" -name "*.tar.gz" -mtime +7 -delete

echo "Backup concluído: \$DATE"
EOF
    
    chmod +x /usr/local/bin/backup-$APP_NAME.sh
    
    # Configurar cron jobs
    (crontab -l 2>/dev/null; echo "*/5 * * * * /usr/local/bin/check-$APP_NAME.sh >> /var/log/health-check.log 2>&1") | crontab -
    (crontab -l 2>/dev/null; echo "0 2 * * * /usr/local/bin/backup-$APP_NAME.sh >> /var/log/backup.log 2>&1") | crontab -
}

# Função para configurar rotação de logs
configure_log_rotation() {
    log "Configurando rotação de logs..."
    
    cat > /etc/logrotate.d/$APP_NAME << EOF
/var/log/nginx/${APP_NAME}_*.log {
    daily
    missingok
    rotate 52
    compress
    delaycompress
    notifempty
    create 644 www-data www-data
    postrotate
        systemctl reload nginx
    endscript
}

/var/log/gunicorn/*.log {
    daily
    missingok
    rotate 52
    compress
    delaycompress
    notifempty
    create 644 $APP_USER $APP_USER
    postrotate
        systemctl reload $APP_NAME
    endscript
}
EOF
}

# Função para verificar se os arquivos da aplicação existem
check_app_files() {
    if [[ ! -f "$APP_DIR/src/main.py" ]]; then
        warning "Arquivos da aplicação não encontrados em $APP_DIR"
        info "Por favor, copie os arquivos da aplicação para $APP_DIR antes de continuar"
        info "Exemplo: scp -r /caminho/local/huawei_mac_finder_web/* root@servidor:$APP_DIR/"
        read -p "Pressione Enter após copiar os arquivos..."
    fi
}

# Função para iniciar serviços
start_services() {
    log "Iniciando serviços..."
    
    systemctl start "$APP_NAME.service"
    systemctl status "$APP_NAME.service" --no-pager
}

# Função para executar testes finais
run_tests() {
    log "Executando testes finais..."
    
    # Teste de conectividade local
    sleep 5
    if curl -f http://localhost/health > /dev/null 2>&1; then
        log "✓ Teste de saúde local passou"
    else
        error "✗ Teste de saúde local falhou"
    fi
    
    # Teste HTTPS se SSL foi configurado
    if curl -f https://"$DOMAIN"/health > /dev/null 2>&1; then
        log "✓ Teste HTTPS passou"
    else
        warning "✗ Teste HTTPS falhou - verifique configuração SSL"
    fi
}

# Função para exibir informações finais
show_final_info() {
    echo
    echo -e "${GREEN}=== Implantação Concluída ===${NC}"
    echo
    info "Aplicação disponível em:"
    info "  HTTP:  http://$DOMAIN"
    info "  HTTPS: https://$DOMAIN"
    echo
    info "Comandos úteis:"
    info "  Status do serviço: sudo systemctl status $APP_NAME"
    info "  Logs da aplicação: sudo journalctl -u $APP_NAME -f"
    info "  Logs do Nginx: sudo tail -f /var/log/nginx/${APP_NAME}_access.log"
    info "  Verificação de saúde: /usr/local/bin/check-$APP_NAME.sh"
    info "  Backup manual: /usr/local/bin/backup-$APP_NAME.sh"
    echo
    log "Implantação concluída com sucesso!"
}

# Função principal
main() {
    echo -e "${BLUE}"
    echo "=================================================="
    echo "  Script de Implantação - Huawei MAC Finder"
    echo "=================================================="
    echo -e "${NC}"
    
    check_root
    collect_info
    
    log "Iniciando implantação..."
    
    update_system
    create_app_user
    setup_directories
    check_app_files
    install_python_deps
    create_gunicorn_config
    create_systemd_service
    configure_nginx
    configure_firewall
    configure_fail2ban
    create_maintenance_scripts
    configure_log_rotation
    start_services
    configure_ssl
    run_tests
    show_final_info
}

# Executar função principal
main "$@"

