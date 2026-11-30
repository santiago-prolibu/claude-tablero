# claude-tablero

¿Cuál cuenta de Claude uso ahora? Tablero de cupo (5 h + semanal + Fable),
mapeo compu ↔ cuenta, última actividad de todos los compus (macOS, Linux y
Windows) y consumo de tokens por modelo, cuenta y máquina (hoy / 7 / 14 días,
filtrable por cuenta o máquina).

- **Tablero web:** https://santiago-prolibu.github.io/claude-tablero/
- **Terminal:** `cuentas`

## Instalar en un compu nuevo

macOS y Linux (también dentro de WSL):

```bash
curl -fsSL https://raw.githubusercontent.com/santiago-prolibu/claude-tablero/main/instalar.sh | bash
```

Windows, en PowerShell:

```powershell
irm https://raw.githubusercontent.com/santiago-prolibu/claude-tablero/main/instalar.ps1 | iex
```

Pide el PAT de GitHub (scope `gist`) la primera vez. Queda reportando cada
5 min con el programador de cada sistema:

| Sistema | Programador | Login de Claude Code | Comando `cuentas` |
|---|---|---|---|
| macOS | launchd (`com.prolibu.claude-tablero`) | Keychain; en el primer reporte marcar "Permitir siempre" | `/usr/local/bin` o `~/.local/bin` |
| Linux | cron; sin cron, un timer de systemd de usuario | `~/.claude/.credentials.json` | `/usr/local/bin` o `~/.local/bin` |
| Windows | Programador de tareas (`claude-tablero`) | `%USERPROFILE%\.claude\.credentials.json` | `%USERPROFILE%\.claude-tablero\bin` (lo agrega al PATH) |

Requiere Python 3.7 o superior (en Mac ya viene; en Windows, el de
python.org o el de la Store).

## Cómo funciona

Cada compu corre `reportar.py` cada 5 min: lee la cuenta activa de
`~/.claude.json`, el cupo del endpoint OAuth de uso (incluido el límite
semanal de Fable), la última actividad y los tokens por día y modelo de los
`.jsonl` de `~/.claude/projects/`, y actualiza su entrada en un gist
(`estado.json`). La página y el comando `cuentas` leen ese gist. Diseño
completo en `docs/superpowers/specs/`.

El token para consultar el cupo sale del login de Claude Code: en Mac del
Keychain y, si ahí no está, del archivo de credenciales; en Linux y Windows
siempre del archivo. Un archivo sin token deja `credenciales sin accessToken`
en el log, solo con los nombres de sus claves.

El nombre con el que figura cada compu es el de siempre: `LocalHostName` en
Mac y `hostname -s` en Mac y Linux; Windows usa el nombre del equipo. No se
cambia la fuente porque un compu con nombre nuevo deja un fantasma en el gist
durante una semana.

Si la API no manda el límite de 5 h de una cuenta (`five_hour: null`), el
reporte guarda `cinco_horas: { pct: 0, resetea: null, no_reportado: true }`:
se pinta «no reportado» y la cuenta se ordena por su semanal. El `pct` sigue
siendo un número para no romper los `cuentas` ya instalados, que leen el mismo
gist (uno viejo muestra 0 % hasta actualizarlo). Una respuesta que no se pueda
interpretar deja `uso sin cupo legible` en `~/.claude-tablero/reportar.log`.

## Actualizar un compu ya instalado

`reportar.py` y `cuentas` se instalan por copia: publicar en `main` solo
actualiza la página. Para que un compu tome una versión nueva, vuelve a correr
el mismo comando de instalación de su sistema (es idempotente y no pide el PAT
otra vez). En Linux reemplaza las líneas del crontab que apunten a
`~/.claude-tablero/reportar.py`; si el reporte se programó a mano con otra
ruta o con un timer propio, hay que quitarlo antes o reportará dos veces.

Para probar la página con otro estado (p. ej. uno local) sin tocar el gist:
`index.html?estado=<url-del-json>`.

## Tests

```bash
python3 -m unittest discover -s tests -v
node --test tests/agregacion.test.js
```

`tests/test_instalar.py` corre `instalar.sh` en un HOME temporal con
`curl`, `launchctl`, `crontab` y `systemctl` de mentira (Mac y Linux).
`instalar.ps1` no tiene tests: se prueba a mano en un Windows.
