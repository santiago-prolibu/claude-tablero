#!/bin/bash
# Instala el reportero del tablero de cuentas de Claude en este compu (macOS o Linux). Idempotente.
# En Windows se usa instalar.ps1 desde PowerShell (ver README).
set -euo pipefail

RAW="https://raw.githubusercontent.com/santiago-prolibu/claude-tablero/main"
DIR="$HOME/.claude-tablero"
LABEL="com.prolibu.claude-tablero"

case "$(uname -s)" in
  Darwin) SISTEMA=mac;   PY=/usr/bin/python3 ;;
  Linux)  SISTEMA=linux; PY="$(command -v python3 || true)" ;;
  *)
    echo "Este instalador es para macOS y Linux. En Windows abre PowerShell y corre:"
    echo "  irm $RAW/instalar.ps1 | iex"
    exit 1 ;;
esac
if [ -z "$PY" ]; then
  echo "Falta python3. Instálalo (p. ej. sudo apt install python3) y vuelve a correr esto."
  exit 1
fi

programar_mac() {
  local plist="$HOME/Library/LaunchAgents/$LABEL.plist"
  mkdir -p "$HOME/Library/LaunchAgents"
  curl -fsSL "$RAW/com.prolibu.claude-tablero.plist" | sed "s|__HOME__|$HOME|g" > "$plist.tmp" && mv "$plist.tmp" "$plist"
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$plist"
}

programar_linux() {
  if command -v crontab >/dev/null 2>&1; then
    # `crontab -l` sale con 1 si todavía no hay crontab y `grep -v` con 1 si no deja ninguna línea:
    # con `set -e -o pipefail` cualquiera de los dos mataría una instalación limpia. El grep saca
    # toda línea previa que apunte a ~/.claude-tablero/reportar.py para no reportar dos veces.
    # Se lee entero ANTES de reescribir: en la misma tubería, `crontab -` puede vaciar lo que
    # `crontab -l` todavía no terminó de leer.
    local previas
    previas="$(crontab -l 2>/dev/null | grep -v '\.claude-tablero/reportar\.py' || true)"
    {
      [ -z "$previas" ] || printf '%s\n' "$previas"
      echo "*/5 * * * * \"$PY\" \"$DIR/reportar.py\" >> \"$DIR/cron.log\" 2>&1"
    } | crontab -
    # Una instalación anterior en un equipo sin cron pudo dejar el timer de systemd.
    systemctl --user disable --now claude-tablero.timer >/dev/null 2>&1 || true
    echo "programado con cron: cada 5 min"
    if command -v pgrep >/dev/null 2>&1 && ! pgrep -x cron >/dev/null 2>&1 && ! pgrep -x crond >/dev/null 2>&1; then
      echo "aviso: cron está instalado pero no veo el servicio corriendo (pasa en WSL): sudo service cron start"
    fi
  elif systemctl --user show-environment >/dev/null 2>&1; then
    local unidades="$HOME/.config/systemd/user"
    mkdir -p "$unidades"
    cat > "$unidades/claude-tablero.service" <<EOF
[Unit]
Description=Reportero del tablero de cuentas de Claude

[Service]
Type=oneshot
ExecStart="$PY" "$DIR/reportar.py"
EOF
    cat > "$unidades/claude-tablero.timer" <<EOF
[Unit]
Description=Reportero del tablero de cuentas de Claude, cada 5 min

[Timer]
OnCalendar=*:0/5
AccuracySec=30s

[Install]
WantedBy=timers.target
EOF
    systemctl --user daemon-reload
    systemctl --user enable --now claude-tablero.timer
    echo "programado con systemd (timer de usuario): cada 5 min"
    echo "aviso: si este equipo trabaja sin sesión abierta, activa: loginctl enable-linger $(id -un)"
  else
    echo "aviso: no encontré cron ni systemd de usuario; el reporte NO quedó programado."
    echo "       Programa este comando cada 5 minutos con lo que use este equipo:"
    echo "       \"$PY\" \"$DIR/reportar.py\""
  fi
}

mkdir -p "$DIR"

# 1. PAT (solo la primera vez)
if [ ! -s "$DIR/token" ]; then
  printf "Pega el PAT de GitHub (scope gist): "
  read -r -s TOKEN < /dev/tty
  echo
  printf '%s' "$TOKEN" > "$DIR/token"
  chmod 600 "$DIR/token"
fi

# 2. Scripts
curl -fsSL "$RAW/reportar.py" -o "$DIR/reportar.py"
DESTINO_CMD="/usr/local/bin/cuentas"
if ! curl -fsSL "$RAW/cuentas.py" -o "$DESTINO_CMD" 2>/dev/null; then
  mkdir -p "$HOME/.local/bin"
  DESTINO_CMD="$HOME/.local/bin/cuentas"
  curl -fsSL "$RAW/cuentas.py" -o "$DESTINO_CMD"
  echo "aviso: instalado en $DESTINO_CMD — asegúrate de tener ~/.local/bin en el PATH"
fi
chmod +x "$DESTINO_CMD"

# 3. Reporte cada 5 min: launchd en Mac; cron (o un timer de systemd) en Linux
"programar_$SISTEMA"

# 4. Primer reporte (en Mac, aquí macOS pregunta por el Keychain → "Permitir siempre")
echo "Primer reporte…"
"$PY" "$DIR/reportar.py" && echo "ok — mira el tablero" || echo "fallo; revisa $DIR/reportar.log"
