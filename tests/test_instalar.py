"""instalar.sh en un HOME temporal, con los programas del sistema de mentira.

El PATH del instalador es SOLO la carpeta de stubs: lo que no se enlaza ahí no existe (así se
prueba un Linux sin cron), y el curl falso solo escribe dentro de $HOME, de modo que nada
toca /usr/local/bin ni el launchd o el crontab reales.
"""
import os, shutil, stat, subprocess, sys, tempfile, unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
REALES = ("mkdir", "chmod", "sed", "mv", "id", "cat", "grep")
STUBS = {
    "uname": 'echo "${FAKE_UNAME:-Linux}"',
    "python3": 'exec "$REAL_PY" "$@"',
    "launchctl": 'echo "$@" >> "$HOME/launchctl.log"',
    "systemctl": 'echo "$@" >> "$HOME/systemctl.log"\n[ "${FAKE_SYSTEMD:-0}" = 1 ]',
    "pgrep": '[ "${FAKE_CRON_VIVO:-1}" = 1 ]',
    "crontab": '''f="$HOME/crontab.txt"
case "$1" in
  -l) [ -f "$f" ] || { echo "no crontab for x" >&2; exit 1; }; cat "$f" ;;
  -) cat > "$f" ;;
  *) exit 2 ;;
esac''',
    # Sirve los archivos del repo; reportar.py sale cambiado por uno que solo deja una marca,
    # para que el "primer reporte" no salga a la red.
    "curl": '''dest=""; url=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o) dest="$2"; shift ;;
    -*) ;;
    *) url="$1" ;;
  esac
  shift
done
nombre="${url##*/}"
origen="$REPO/$nombre"
[ "$nombre" = "reportar.py" ] && origen="$STUBS_DIR/reportar_falso.py"
[ -f "$origen" ] || exit 22
[ -n "$dest" ] || { cat "$origen"; exit 0; }
case "$dest" in "$HOME"/*) cat "$origen" > "$dest" ;; *) exit 23 ;; esac''',
}
REPORTAR_FALSO = 'import os, pathlib\npathlib.Path(os.environ["HOME"], "primer-reporte").write_text("ok")\n'
LINEA = ".claude-tablero/reportar.py"


@unittest.skipIf(os.name == "nt", "instalar.sh es de macOS y Linux")
class TestInstalarSh(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = Path(self.tmp.name) / "casa de ana"   # con espacio: las rutas van entre comillas
        self.stubs = Path(self.tmp.name) / "stubs"
        self.home.mkdir()
        self.stubs.mkdir()
        (self.stubs / "reportar_falso.py").write_text(REPORTAR_FALSO)
        for nombre in REALES:
            os.symlink(shutil.which(nombre), self.stubs / nombre)

    def _stub(self, *nombres):
        for nombre in nombres:
            p = self.stubs / nombre
            p.write_text("#!/bin/sh\n" + STUBS[nombre] + "\n")
            p.chmod(p.stat().st_mode | stat.S_IXUSR)

    def _token(self):
        (self.home / ".claude-tablero").mkdir(exist_ok=True)
        (self.home / ".claude-tablero" / "token").write_text("ghp_x")

    def _instalar(self, sistema, **env):
        self._stub("uname", "curl")
        entorno = {"HOME": str(self.home), "PATH": str(self.stubs), "REPO": str(REPO),
                   "STUBS_DIR": str(self.stubs), "REAL_PY": sys.executable, "FAKE_UNAME": sistema, **env}
        return subprocess.run(["/bin/bash", str(REPO / "instalar.sh")], env=entorno,
                              capture_output=True, text=True)

    def _crontab(self):
        return (self.home / "crontab.txt").read_text().splitlines()

    def _comunes(self, r):
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertTrue((self.home / ".claude-tablero" / "reportar.py").exists())
        cuentas = self.home / ".local" / "bin" / "cuentas"
        self.assertEqual(cuentas.read_text(), (REPO / "cuentas.py").read_text())
        self.assertTrue(os.access(cuentas, os.X_OK))
        self.assertTrue((self.home / "primer-reporte").exists(), r.stdout + r.stderr)
        self.assertIn("ok — mira el tablero", r.stdout)

    @unittest.skipUnless(os.path.exists("/usr/bin/python3"), "la rama de Mac usa /usr/bin/python3")
    def test_mac_instala_con_launchd_y_no_toca_cron(self):
        self._token()
        self._stub("launchctl", "crontab", "systemctl")
        r = self._instalar("Darwin")
        self._comunes(r)
        plist = self.home / "Library" / "LaunchAgents" / "com.prolibu.claude-tablero.plist"
        self.assertNotIn("__HOME__", plist.read_text())
        self.assertIn(f"<string>{self.home}/.claude-tablero/reportar.py</string>", plist.read_text())
        self.assertIn("<string>/usr/bin/python3</string>", plist.read_text())
        uid = os.getuid()
        self.assertEqual((self.home / "launchctl.log").read_text().splitlines(),
                         [f"bootout gui/{uid}/com.prolibu.claude-tablero", f"bootstrap gui/{uid} {plist}"])
        self.assertFalse((self.home / "crontab.txt").exists())
        self.assertFalse((self.home / "systemctl.log").exists())

    def test_linux_sin_crontab_previo_deja_una_linea(self):
        # crontab -l sale con 1 y grep -v sin salida tambien: con set -e mataban la instalacion.
        self._token()
        self._stub("python3", "crontab", "systemctl", "pgrep")
        r = self._instalar("Linux")
        self._comunes(r)
        (linea,) = self._crontab()
        self.assertEqual(linea, f'*/5 * * * * "{self.stubs}/python3" "{self.home}/{LINEA}" '
                                f'>> "{self.home}/.claude-tablero/cron.log" 2>&1')
        self.assertIn("programado con cron", r.stdout)
        self.assertNotIn("aviso: cron", r.stdout)
        self.assertFalse((self.home / "launchctl.log").exists())
        self.assertFalse((self.home / "Library" / "LaunchAgents").exists())

    def test_linux_reemplaza_la_linea_previa_y_respeta_las_ajenas(self):
        self._token()
        self._stub("python3", "crontab", "systemctl", "pgrep")
        (self.home / "crontab.txt").write_text(
            "0 9 * * * /usr/bin/true\n*/5 * * * * python3 /home/x/.claude-tablero/reportar.py\n")
        for _ in range(2):   # idempotente: la segunda corrida no duplica
            self._comunes(self._instalar("Linux"))
            lineas = self._crontab()
            self.assertEqual(lineas[0], "0 9 * * * /usr/bin/true")
            self.assertEqual(len([l for l in lineas if LINEA in l]), 1, lineas)
            self.assertEqual(len(lineas), 2, lineas)
            self.assertIn(str(self.home), lineas[1])

    def test_linux_avisa_si_cron_no_esta_corriendo(self):
        self._token()
        self._stub("python3", "crontab", "systemctl", "pgrep")
        r = self._instalar("Linux", FAKE_CRON_VIVO="0")
        self._comunes(r)
        self.assertIn("aviso: cron está instalado pero no veo el servicio corriendo", r.stdout)

    def test_linux_sin_cron_usa_un_timer_de_systemd(self):
        self._token()
        self._stub("python3", "systemctl")
        r = self._instalar("Linux", FAKE_SYSTEMD="1")
        self._comunes(r)
        unidades = self.home / ".config" / "systemd" / "user"
        self.assertIn(f'ExecStart="{self.stubs}/python3" "{self.home}/{LINEA}"',
                      (unidades / "claude-tablero.service").read_text())
        self.assertIn("OnCalendar=*:0/5", (unidades / "claude-tablero.timer").read_text())
        llamadas = (self.home / "systemctl.log").read_text().splitlines()
        self.assertEqual(llamadas[-2:], ["--user daemon-reload", "--user enable --now claude-tablero.timer"])

    def test_linux_sin_programador_lo_dice_y_no_falla(self):
        self._token()
        self._stub("python3", "systemctl")
        r = self._instalar("Linux")
        self._comunes(r)
        self.assertIn("NO quedó programado", r.stdout)

    def test_linux_sin_python_no_instala_nada(self):
        self._token()
        self._stub("crontab")
        r = self._instalar("Linux")
        self.assertEqual(r.returncode, 1)
        self.assertIn("Falta python3", r.stdout)
        self.assertFalse((self.home / ".claude-tablero" / "reportar.py").exists())

    def test_otro_sistema_manda_al_instalador_de_powershell(self):
        self._stub("python3", "crontab")
        r = self._instalar("MINGW64_NT-10.0-22631")
        self.assertEqual(r.returncode, 1)
        self.assertIn("instalar.ps1 | iex", r.stdout)
        self.assertFalse((self.home / ".claude-tablero").exists())


class TestInstalarPs1(unittest.TestCase):
    """No hay Windows donde correrlo en los tests: al menos se cuidan las trampas de PowerShell 5.1."""
    TEXTO = (REPO / "instalar.ps1").read_bytes()

    def _codigo(self):
        return [l for l in self.TEXTO.decode("ascii").splitlines() if not l.lstrip().startswith("#")]

    def test_es_solo_ascii(self):
        # 5.1 lee un .ps1 sin BOM con la pagina de codigos local: una tilde saldria rota.
        self.assertEqual([b for b in self.TEXTO if b > 126], [])

    def test_no_usa_sintaxis_de_powershell_7(self):
        codigo = "\n".join(self._codigo())
        for operador in ("&&", "||", "??", "?."):
            self.assertNotIn(operador, codigo)

    def test_no_usa_exit(self):
        # Se pega con "irm | iex": un exit cerraria la ventana de quien lo corre.
        self.assertFalse([l for l in self._codigo() if l.strip().startswith("exit")])


if __name__ == "__main__":
    unittest.main()
