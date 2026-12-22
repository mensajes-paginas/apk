#!/usr/bin/env bash
# ============================================================================
#  doctor-sam.sh  -  revisa un APK en el telefono (Termux), sin Java ni Gradle
#  version 1.0  -  22 de diciembre de 2026
#
#  Que hace: abre el APK y comprueba, una por una:
#     1. que el archivo exista y sea un APK de verdad
#     2. que su sha256 coincida con el que se publico para esa version
#     3. que el zip este sano (sin corrupcion ni entradas raras)
#     4. que la firma sea la misma de siempre (y que no vaya sin firmar)
#     5. que el paquete, el versionCode y la version sean los que dicen
#     6. que los archivos dex esten enteros
#     7. que no traiga llaves ni contrasenas dentro
#     8. que las clases y los textos esperados esten adentro
#
#  Uso:
#     bash doctor-sam.sh                      revisa el APK mas nuevo que encuentre
#     bash doctor-sam.sh archivo.apk          revisa ese APK
#     bash doctor-sam.sh archivo.apk --registrar    guarda este APK como referencia
#     bash doctor-sam.sh archivo.apk --sha256 <hash> --firma <huella> --version-code <n>
#     bash doctor-sam.sh --ayuda
#
#  Necesita: bash, python3 (pkg install python) y, si esta, unzip.
#  No necesita Java, ni Gradle, ni el SDK de Android.
# ============================================================================

VERSION_SCRIPT="1.0"
AQUI="$(cd "$(dirname "$0")" 2>/dev/null && pwd)"

# ---------------------------------------------------------------------------
# Referencias por omision. Se pueden cambiar con un archivo doctor-sam.conf
# junto al script, o con las opciones de la linea de comandos.
# ---------------------------------------------------------------------------
FIRMA_ESPERADA_DEF="44:EE:A0:23:EE:21:12:B6:EA:1B:D0:2F:6D:FC:93:5C:A1:4A:1D:FE:A7:6C:85:35:B6:B0:0D:2C:2C:C2:74:A9"
PAQUETE_ESPERADO_DEF=""
VERSION_CODE_ESPERADO_DEF=""
VERSION_NAME_ESPERADO_DEF=""
SHA256_ESPERADO_DEF=""
MANIFIESTO_URL_DEF="https://raw.githubusercontent.com/mensajes-paginas/apk/main/manifiesto-mensajes.json"
CLASES_ESPERADAS_DEF="Broker Llaves Bloqueo pantallaDesbloqueo MenuMensaje Canal"
TEXTOS_ESPERADOS_DEF="Novedades Estados Ajustes Huella"
TAMANO_MIN_DEF="1000000"

# ---------------------------------------------------------------------------
# Colores (solo si la salida es una terminal)
# ---------------------------------------------------------------------------
if [ -t 1 ] && [ "${TERM:-dumb}" != "dumb" ]; then
  C_OK=$'\033[32m'; C_NO=$'\033[31m'; C_AV=$'\033[33m'; C_GR=$'\033[90m'; C_FIN=$'\033[0m'; C_TIT=$'\033[1m'
else
  C_OK=""; C_NO=""; C_AV=""; C_GR=""; C_FIN=""; C_TIT=""
fi

# ---------------------------------------------------------------------------
# Contadores y funciones de salida
# ---------------------------------------------------------------------------
N_OK=0; N_NO=0; N_AV=0; N_SR=0; N_NP=0
REPORTE=""

di() { printf '%s\n' "$*"; REPORTE="$REPORTE$*
"; }
titulo() { di ""; di "${C_TIT}$*${C_FIN}"; }

marca_ok()   { N_OK=$((N_OK+1)); }
marca_no()   { N_NO=$((N_NO+1)); }
marca_av()   { N_AV=$((N_AV+1)); }
marca_sr()   { N_SR=$((N_SR+1)); }
marca_np()   { N_NP=$((N_NP+1)); }

# $1 numero, $2 titulo, $3 estado, $4 detalle
chk() {
  local num="$1" tit="$2" est="$3" det="${4:-}"
  local etiqueta color
  case "$est" in
    PASA)           etiqueta="PASA";      color="$C_OK"; marca_ok ;;
    "NO PASA")      etiqueta="NO PASA";   color="$C_NO"; marca_no ;;
    AVISO)          etiqueta="AVISO";     color="$C_AV"; marca_av ;;
    "SIN REFERENCIA") etiqueta="SIN REF."; color="$C_GR"; marca_sr ;;
    "NO SE PUDO")   etiqueta="NO SE PUDO"; color="$C_AV"; marca_np ;;
    *)              etiqueta="$est";      color="" ;;
  esac
  di "$(printf '%2s' "$num"). [${color}${etiqueta}${C_FIN}] ${tit}"
  if [ -n "$det" ]; then
    while IFS= read -r linea; do
      di "        $linea"
    done <<< "$det"
  fi
}

# ---------------------------------------------------------------------------
# Ayuda
# ---------------------------------------------------------------------------
ayuda() {
  cat <<'AYUDA'
doctor-sam.sh - revisa un APK en el telefono, sin Java ni Gradle

  bash doctor-sam.sh [archivo.apk] [opciones]

Si no le das archivo, busca el .apk mas nuevo en la carpeta actual, en
~/storage/downloads y en ~/Download.

Opciones:
  --registrar          guarda los datos de este APK como referencia
                       (crea doctor-sam.conf junto al script)
  --conf ARCHIVO       usa ese archivo de referencias
  --sha256 HASH        espera ese sha256
  --firma HUELLA       espera ese certificado (sha256 del certificado)
  --version-code N     espera ese versionCode
  --paquete NOMBRE     espera ese paquete (com.example.app)
  --sin-red            no consulta el manifiesto publicado en internet
  --sin-reporte        no escribe el archivo de reporte
  --ayuda              esta ayuda

Lo que este script NO puede hacer (y no finge):
  - No abre la app ni prueba pantallas: eso necesita el telefono en la mano.
  - No compara contra el codigo fuente: eso necesita el arbol del proyecto.
  - No dice si una funcion "sirve": dice si su clase y su texto estan dentro.
AYUDA
}

# ---------------------------------------------------------------------------
# Argumentos
# ---------------------------------------------------------------------------
APK=""
HACER_REGISTRO=0
CONF=""
REF_SHA256=""
REF_FIRMA=""
REF_VERSION_CODE=""
REF_PAQUETE=""
USAR_RED=1
ESCRIBIR_REPORTE=1

while [ $# -gt 0 ]; do
  case "$1" in
    --ayuda|-h|--help) ayuda; exit 0 ;;
    --registrar) HACER_REGISTRO=1 ;;
    --conf) shift; CONF="${1:-}" ;;
    --sha256) shift; REF_SHA256="${1:-}" ;;
    --firma) shift; REF_FIRMA="${1:-}" ;;
    --version-code) shift; REF_VERSION_CODE="${1:-}" ;;
    --paquete) shift; REF_PAQUETE="${1:-}" ;;
    --sin-red) USAR_RED=0 ;;
    --sin-reporte) ESCRIBIR_REPORTE=0 ;;
    -*) echo "Opcion desconocida: $1 (usa --ayuda)" >&2; exit 2 ;;
    *) if [ -z "$APK" ]; then APK="$1"; else echo "Sobra el argumento: $1" >&2; exit 2; fi ;;
  esac
  shift
done

# ---------------------------------------------------------------------------
# Archivo de referencias (opcional)
# ---------------------------------------------------------------------------
[ -z "$CONF" ] && [ -f "$AQUI/doctor-sam.conf" ] && CONF="$AQUI/doctor-sam.conf"

FIRMA_ESPERADA="$FIRMA_ESPERADA_DEF"
PAQUETE_ESPERADO="$PAQUETE_ESPERADO_DEF"
VERSION_CODE_ESPERADO="$VERSION_CODE_ESPERADO_DEF"
VERSION_NAME_ESPERADO="$VERSION_NAME_ESPERADO_DEF"
SHA256_ESPERADO="$SHA256_ESPERADO_DEF"
MANIFIESTO_URL="$MANIFIESTO_URL_DEF"
CLASES_ESPERADAS="$CLASES_ESPERADAS_DEF"
TEXTOS_ESPERADOS="$TEXTOS_ESPERADOS_DEF"
TAMANO_MIN="$TAMANO_MIN_DEF"

if [ -n "$CONF" ] && [ -f "$CONF" ]; then
  while IFS= read -r linea; do
    case "$linea" in ''|\#*) continue ;; esac
    clave="${linea%%=*}"
    valor="${linea#*=}"
    valor="${valor%\"}"; valor="${valor#\"}"
    clave="$(printf '%s' "$clave" | tr -d '[:space:]')"
    case "$clave" in
      FIRMA_ESPERADA)          FIRMA_ESPERADA="$valor" ;;
      PAQUETE_ESPERADO)        PAQUETE_ESPERADO="$valor" ;;
      VERSION_CODE_ESPERADO)   VERSION_CODE_ESPERADO="$valor" ;;
      VERSION_NAME_ESPERADO)   VERSION_NAME_ESPERADO="$valor" ;;
      SHA256_ESPERADO)         SHA256_ESPERADO="$valor" ;;
      MANIFIESTO_URL)          MANIFIESTO_URL="$valor" ;;
      CLASES_ESPERADAS)        CLASES_ESPERADAS="$valor" ;;
      TEXTOS_ESPERADOS)        TEXTOS_ESPERADOS="$valor" ;;
      TAMANO_MIN)              TAMANO_MIN="$valor" ;;
    esac
  done < "$CONF"
fi

# Lo que llega por linea de comandos manda sobre todo lo anterior
[ -n "$REF_SHA256" ] && SHA256_ESPERADO="$REF_SHA256"
[ -n "$REF_FIRMA" ] && FIRMA_ESPERADA="$REF_FIRMA"
[ -n "$REF_VERSION_CODE" ] && VERSION_CODE_ESPERADO="$REF_VERSION_CODE"
[ -n "$REF_PAQUETE" ] && PAQUETE_ESPERADO="$REF_PAQUETE"

# ---------------------------------------------------------------------------
# Buscar el APK si no lo dieron
# ---------------------------------------------------------------------------
if [ -z "$APK" ]; then
  CANDIDATOS=""
  for d in "." "$HOME/storage/downloads" "$HOME/storage/shared/Download" "$HOME/Download" "$HOME/Downloads" "$HOME/Descargas" "/sdcard/Download"; do
    [ -d "$d" ] || continue
    for f in "$d"/*.apk "$d"/*.APK; do
      [ -f "$f" ] && CANDIDATOS="$CANDIDATOS$f
"
    done
  done
  APK="$(printf '%s' "$CANDIDATOS" | sed '/^$/d' | while IFS= read -r f; do printf '%s\t%s\n' "$(stat -c %Y "$f" 2>/dev/null || echo 0)" "$f"; done | sort -rn | head -1 | cut -f2-)"
  if [ -z "$APK" ]; then
    echo "No encontre ningun .apk. Pasa la ruta: bash doctor-sam.sh /ruta/al/archivo.apk" >&2
    exit 2
  fi
  echo "Reviso el APK mas nuevo que encontre: $APK"
fi

if [ ! -f "$APK" ]; then
  echo "No existe el archivo: $APK" >&2
  exit 2
fi

APK_ABS="$(cd "$(dirname "$APK")" && pwd)/$(basename "$APK")"
NOMBRE_APK="$(basename "$APK")"
FECHA_HOY="$(date '+%Y-%m-%d %H:%M')"

# ---------------------------------------------------------------------------
# Cabecera del reporte
# ---------------------------------------------------------------------------
titulo "REVISION DE APK CON doctor-sam.sh v$VERSION_SCRIPT"
di "APK:    $APK_ABS"
di "Fecha:  $FECHA_HOY"
di "Telefono: $(uname -m) / $(getprop ro.build.version.release 2>/dev/null || echo 'android desconocido')"

# ---------------------------------------------------------------------------
# Chequeo 1: existe y es un APK
# ---------------------------------------------------------------------------
TAMANO="$(wc -c < "$APK" 2>/dev/null | tr -d ' ')"
CABECERA="$(head -c 2 "$APK" 2>/dev/null)"
if [ -n "$TAMANO" ] && [ "$TAMANO" -gt 0 ] 2>/dev/null && [ "$CABECERA" = "PK" ]; then
  if [ "$TAMANO" -lt "${TAMANO_MIN:-0}" ] 2>/dev/null; then
    chk 1 "El APK existe y es un APK" "AVISO" "Pesa $TAMANO bytes, menos de lo normal ($TAMANO_MIN). Puede estar cortado o ser un archivo equivocado."
  else
    chk 1 "El APK existe y es un APK" "PASA" "Pesa $TAMANO bytes y empieza como un zip (PK)."
  fi
else
  chk 1 "El APK existe y es un APK" "NO PASA" "Pesa $TAMANO bytes y empieza con '$CABECERA'. No es un APK valido."
  di ""
  di "Me detengo: sin un APK no hay nada mas que revisar."
  exit 1
fi

# ---------------------------------------------------------------------------
# Chequeo 2: sha256
# ---------------------------------------------------------------------------
if command -v sha256sum >/dev/null 2>&1; then
  SHA_REAL="$(sha256sum "$APK" | cut -d' ' -f1)"
elif command -v python3 >/dev/null 2>&1; then
  SHA_REAL="$(python3 -c 'import hashlib,sys;h=hashlib.sha256();f=open(sys.argv[1],"rb")
while True:
    b=f.read(1<<20)
    if not b: break
    h.update(b)
print(h.hexdigest())' "$APK")"
else
  SHA_REAL=""
fi

REF_SHA_ORIGEN=""
REF_SHA_VALOR="$SHA256_ESPERADO"
if [ -z "$REF_SHA_VALOR" ] && [ "$USAR_RED" = "1" ] && [ -n "$MANIFIESTO_URL" ] && command -v curl >/dev/null 2>&1; then
  MANIF="$(curl -fsSL --max-time 20 "$MANIFIESTO_URL" 2>/dev/null)"
  if [ -n "$MANIF" ]; then
    REF_SHA_VALOR="$(printf '%s' "$MANIF" | python3 -c '
import json,sys
nombre=sys.argv[1]
try: d=json.load(sys.stdin)
except Exception: sys.exit(0)
for clave,ap in d.items():
    if not isinstance(ap,dict): continue
    if ap.get("apk","").split("/")[-1]==nombre or ap.get("url","").split("/")[-1]==nombre:
        print(ap.get("sha256","")); break
' "$NOMBRE_APK" 2>/dev/null)"
    [ -n "$REF_SHA_VALOR" ] && REF_SHA_ORIGEN="manifiesto publicado ($MANIFIESTO_URL)"
  fi
fi

if [ -z "$SHA_REAL" ]; then
  chk 2 "El sha256 coincide" "NO SE PUDO" "No hay sha256sum ni python3 para calcularlo."
elif [ -z "$REF_SHA_VALOR" ]; then
  chk 2 "El sha256 coincide" "SIN REFERENCIA" "Tu sha256 es:
$SHA_REAL
No hay contra que compararlo (no me diste --sha256 y no pude leer el manifiesto publicado). Comparalo tu con el que te pasaron."
elif [ "$SHA_REAL" = "$(printf '%s' "$REF_SHA_VALOR" | tr 'A-F' 'a-f')" ]; then
  chk 2 "El sha256 coincide" "PASA" "sha256 $SHA_REAL
Igual al de la referencia: $REF_SHA_ORIGEN${REF_SHA_ORIGEN:+}"
else
  chk 2 "El sha256 coincide" "NO PASA" "El tuyo:      $SHA_REAL
El esperado:  $REF_SHA_VALOR
El archivo no es el que se publico. Se bajo mal, se corto, o lo cambiaron."
fi

# ---------------------------------------------------------------------------
# A partir de aqui hace falta python3 para leer el binario
# ---------------------------------------------------------------------------
PY=""
if command -v python3 >/dev/null 2>&1; then
  TMPD="$(mktemp -d 2>/dev/null || echo /tmp/doctorsam.$$)"
  mkdir -p "$TMPD" 2>/dev/null
  PY="$TMPD/inspeccion.py"
  cat > "$PY" <<'PYFIN'
import sys, os, struct, hashlib, zipfile, zlib, re, json

apk = sys.argv[1]
tokens = [t for t in sys.argv[2:] if t]
salida = []
def em(k, v): salida.append("%s=%s" % (k, v))
def ls(*p): salida.append("|".join(str(x) for x in p))

def u16(b,o): return struct.unpack_from('<H',b,o)[0]
def u32(b,o): return struct.unpack_from('<I',b,o)[0]
def u64(b,o): return struct.unpack_from('<Q',b,o)[0]

# ---------- ASN.1 minimo ----------
def tlv(b, o):
    if o >= len(b): return None
    tag = b[o]; p = o+1
    if p >= len(b): return None
    l = b[p]; p += 1
    if l & 0x80:
        n = l & 0x7f
        if n == 0 or p+n > len(b): return None
        l = int.from_bytes(b[p:p+n], 'big'); p += n
    if p+l > len(b): return None
    return (tag, o, p, l, p+l)

def children(b, node):
    out = []
    if node is None: return out
    _, _, s, l, e = node
    p = s
    while p < e:
        c = tlv(b, p)
        if c is None: break
        out.append(c)
        p = c[4]
    return out

def oid_str(b, node):
    try:
        _, _, s, l, e = node
        v = b[s:e]
        if not v: return ""
        primero = v[0]
        partes = [str(primero // 40), str(primero % 40)]
        n = 0
        for byte in v[1:]:
            n = (n << 7) | (byte & 0x7f)
            if not byte & 0x80:
                partes.append(str(n)); n = 0
        return ".".join(partes)
    except Exception:
        return ""

OIDS = {"2.5.4.3": "CN", "2.5.4.6": "C", "2.5.4.7": "L", "2.5.4.8": "ST",
        "2.5.4.10": "O", "2.5.4.11": "OU", "1.2.840.113549.1.9.1": "correo"}

def nombre(b, node):
    partes = []
    for rdn in children(b, node):
        for at in children(b, rdn):
            kv = children(b, at)
            if len(kv) >= 2:
                o = oid_str(b, kv[0])
                _, _, s, l, e = kv[1]
                try: val = b[s:e].decode('utf-8', 'replace')
                except Exception: val = "?"
                partes.append("%s=%s" % (OIDS.get(o, o), val))
    return ", ".join(partes)

def fecha(node_b, node):
    try:
        _, _, s, l, e = node
        t = node_b[s:e].decode('ascii', 'replace')
        if len(t) == 13 and t.endswith('Z'):          # UTCTime YYMMDDHHMMSSZ
            anio = int(t[0:2])
            anio = anio + 2000 if anio < 70 else anio + 1900
            return "%04d-%s-%s %s:%s:%s" % (anio, t[2:4], t[4:6], t[6:8], t[8:10], t[10:12])
        if len(t) == 15 and t.endswith('Z'):          # GeneralizedTime
            return "%s-%s-%s %s:%s:%s" % (t[0:4], t[4:6], t[6:8], t[8:10], t[10:12], t[12:14])
        return t
    except Exception:
        return "?"

def info_cert(der):
    raiz = tlv(der, 0)
    if raiz is None or raiz[0] != 0x30: return None
    hijos = children(der, raiz)
    if len(hijos) < 3: return None
    tbs = hijos[0]
    campos = children(der, tbs)
    if not campos: return None
    i = 0
    if campos[0][0] == 0xA0: i = 1          # version
    # serial, algoritmo, emisor, validez, sujeto
    if len(campos) < i+5: return None
    emisor = nombre(der, campos[i+2])
    val = children(der, campos[i+3])
    desde = fecha(der, val[0]) if len(val) > 0 else "?"
    hasta = fecha(der, val[1]) if len(val) > 1 else "?"
    sujeto = nombre(der, campos[i+4])
    return {"emisor": emisor, "sujeto": sujeto, "desde": desde, "hasta": hasta}

# ---------- firma ----------
IDS = {0x7109871a: "v2", 0xf05368c0: "v3", 0x1b93ad61: "v3.1",
       0x42726577: "verity", 0x6dff800d: "stamp", 0x2146444e: "v4"}

def buscar_eocd(d):
    n = len(d); ini = max(0, n-65557)
    for i in range(n-22, ini-1, -1):
        if d[i:i+4] != b'PK\x05\x06': continue
        if i+22+u16(d, i+20) != n: continue
        if u32(d, i+16)+u32(d, i+12) > i: continue
        return i
    return -1

def lp(b, o):
    l = u32(b, o)
    return b[o+4:o+4+l], o+4+l

def certs_bloque(valor):
    seq, _ = lp(valor, 0)
    out = []; o = 0
    while o < len(seq):
        firmante, o = lp(seq, o)
        sd, _ = lp(firmante, 0)
        _, o2 = lp(sd, 0)
        certs, _ = lp(sd, o2)
        c = 0
        while c < len(certs):
            der, c = lp(certs, c)
            out.append(der)
    return out

def certs_v1(z):
    out = []
    for n in z.namelist():
        if not n.upper().startswith("META-INF/"): continue
        if not re.search(r'\.(RSA|DSA|EC)$', n, re.I): continue
        blob = z.read(n)
        # PKCS#7: SEQUENCE { OID, [0] { SEQUENCE { ... [0] { cert } } } }
        raiz = tlv(blob, 0)
        try:
            hijo = children(blob, raiz)
            dentro = None
            for c in hijo:
                if c[0] == 0xA0:
                    dentro = children(blob, c)[0]
            if dentro is not None:
                for c in children(blob, dentro):
                    if c[0] == 0xA0:
                        for cert in children(blob, c):
                            if cert[0] == 0x30:
                                out.append(blob[cert[1]:cert[4]])
        except Exception:
            pass
        if not out:
            # plan B: buscar un SEQUENCE que se vea como certificado X.509
            for m in re.finditer(rb'\x30\x82', blob):
                o = m.start()
                nodo = tlv(blob, o)
                if nodo is None: continue
                _, _, _, l, e = nodo
                if l < 400 or e > len(blob): continue
                der = blob[o:e]
                if info_cert(der) is not None:
                    out.append(der); break
    return out

def huella(der):
    return hashlib.sha256(der).hexdigest()

try:
    data = open(apk, 'rb').read()
except Exception as e:
    em("ERROR", "no se pudo leer: %s" % e)
    print("\n".join(salida)); sys.exit(0)

try:
    z = zipfile.ZipFile(apk)
except Exception as e:
    em("ERROR", "no es un zip legible: %s" % e)
    print("\n".join(salida)); sys.exit(0)

nombres = z.namelist()
em("ZIP_ENTRADAS", len(nombres))
_faltan = [e for e in ("AndroidManifest.xml", "classes.dex", "resources.arsc") if e not in nombres]
em("ZIP_FALTAN", ",".join(_faltan) if _faltan else "ninguna")
try:
    malo = z.testzip()
    em("ZIP_CRC", "ok" if malo is None else "mal:%s" % malo)
except Exception as e:
    em("ZIP_CRC", "mal:%s" % e)
raros = [n for n in nombres if n.startswith("/") or ".." in n.split("/")]
em("ZIP_RAROS", len(raros))
for r in raros[:5]: ls("RARO", r)
repes = len(nombres) - len(set(nombres))
em("ZIP_REPETIDAS", repes)

# --- firma
esquemas = []
certs = []
eocd = buscar_eocd(data)
if eocd > 0:
    try:
        cd = u32(data, eocd+16)
        if data[cd-16:cd] == b'APK Sig Block 42':
            tam = u64(data, cd-24)
            ini = cd - tam - 8
            p = ini + 8; fin = cd - 24
            pares = {}
            while p < fin:
                l = u64(data, p); pid = u32(data, p+8)
                pares[pid] = data[p+12:p+8+l]
                p += 8 + l
            for pid in pares:
                if pid in IDS: esquemas.append(IDS[pid])
            for pid in (0x7109871a, 0xf05368c0, 0x1b93ad61):
                if pid in pares:
                    try:
                        certs.extend(certs_bloque(pares[pid]))
                    except Exception:
                        pass
    except Exception:
        pass
if not certs:
    try:
        certs = certs_v1(z)
        if certs: esquemas.append("v1")
    except Exception:
        pass
# quitar repetidos conservando orden
vistos = []
for c in certs:
    if c not in vistos: vistos.append(c)
certs = vistos

if not certs:
    em("FIRMA_ESQUEMAS", "ninguna")
else:
    em("FIRMA_ESQUEMAS", ",".join(esquemas) if esquemas else "?")
    em("FIRMA_CERTS", len(certs))
    em("FIRMA_CERT_SHA256", huella(certs[0]))
    info = info_cert(certs[0]) or {}
    em("FIRMA_SUJETO", info.get("sujeto", ""))
    em("FIRMA_EMISOR", info.get("emisor", ""))
    em("FIRMA_DESDE", info.get("desde", ""))
    em("FIRMA_HASTA", info.get("hasta", ""))
    em("FIRMA_DEBUG", "si" if (b'Android Debug' in certs[0] or b'CN=Android Debug' in certs[0]) else "no")

# --- manifiesto (AXML)
def parse_axml(buf):
    if struct.unpack_from('<H', buf, 0)[0] != 0x0003: raise ValueError("no es AXML")
    off = struct.unpack_from('<H', buf, 2)[0]
    if struct.unpack_from('<H', buf, off)[0] != 0x0001: raise ValueError("sin tabla de textos")
    sp_hdr = struct.unpack_from('<H', buf, off+2)[0]
    sp_size = struct.unpack_from('<I', buf, off+4)[0]
    sc, styc, flags, strs_start, stys_start = struct.unpack_from('<IIIII', buf, off+8)
    utf8 = bool(flags & 0x100)
    offs = [struct.unpack_from('<I', buf, off+sp_hdr+4*i)[0] for i in range(sc)]
    base = off + strs_start
    strs = []
    for o in offs:
        p = base + o
        if utf8:
            n = buf[p]; p += 1
            if n & 0x80: p += 1
            l = buf[p]; p += 1
            if l & 0x80:
                l = ((l & 0x7f) << 8) | buf[p]; p += 1
            strs.append(buf[p:p+l].decode('utf-8', 'replace'))
        else:
            l = struct.unpack_from('<H', buf, p)[0]; p += 2
            if l & 0x8000:
                l = ((l & 0x7fff) << 16) | struct.unpack_from('<H', buf, p)[0]; p += 2
            strs.append(buf[p:p+l*2].decode('utf-16-le', 'replace'))
    resmap = []
    p = off + sp_size
    if struct.unpack_from('<H', buf, p)[0] == 0x0180:
        rm_size = struct.unpack_from('<I', buf, p+4)[0]
        cnt = (rm_size - struct.unpack_from('<H', buf, p+2)[0]) // 4
        resmap = [struct.unpack_from('<I', buf, p+8+4*i)[0] for i in range(cnt)]
        p += rm_size
    elems = []
    while p < len(buf):
        t = struct.unpack_from('<H', buf, p)[0]
        chdr = struct.unpack_from('<H', buf, p+2)[0]
        csize = struct.unpack_from('<I', buf, p+4)[0]
        if csize == 0: break
        if t == 0x0102:
            _, name = struct.unpack_from('<iI', buf, p+chdr)
            astart, asize, acount = struct.unpack_from('<HHH', buf, p+chdr+8)
            attrs = {}
            a = p + chdr + astart
            for i in range(acount):
                ans, aname, araw = struct.unpack_from('<iii', buf, a)
                atype = struct.unpack_from('<H', buf, a+12)[0]
                dval = struct.unpack_from('<i', buf, a+16)[0]
                nm = strs[aname] if 0 <= aname < len(strs) else "?"
                if atype == 0x03:
                    v = strs[dval] if 0 <= dval < len(strs) else ""
                elif atype in (0x10, 0x11, 0x12):
                    v = str(dval)
                else:
                    v = strs[araw] if 0 <= araw < len(strs) else str(dval)
                attrs[nm] = v
                a += asize
            elems.append((strs[name] if 0 <= name < len(strs) else "?", attrs))
        p += csize
    return elems

try:
    elems = parse_axml(z.read('AndroidManifest.xml'))
    for nombre_el, at in elems:
        if nombre_el == 'manifest':
            em("PAQUETE", at.get('package', ''))
            em("VERSION_CODE", at.get('versionCode', ''))
            em("VERSION_NAME", at.get('versionName', ''))
        elif nombre_el == 'uses-sdk':
            em("MIN_SDK", at.get('minSdkVersion', ''))
            em("TARGET_SDK", at.get('targetSdkVersion', ''))
        elif nombre_el == 'uses-permission':
            ls("PERMISO", at.get('name', ''))
        elif nombre_el == 'application':
            em("DEBUGGABLE", at.get('debuggable', '0'))
            em("ETIQUETA", at.get('label', ''))
except Exception as e:
    em("MANIFIESTO_ERROR", str(e))

# --- dex
dex = [n for n in nombres if re.match(r'classes\d*\.dex$', n)]
em("DEX_ARCHIVOS", len(dex))
problemas = []
blob_dex = b""
for d in dex:
    try:
        b = z.read(d)
        blob_dex += b
        if not b.startswith(b'dex\n'):
            problemas.append("%s no empieza como dex" % d); continue
        tam = struct.unpack_from('<I', b, 32)[0]
        if tam != len(b):
            problemas.append("%s dice pesar %d y pesa %d" % (d, tam, len(b)))
        suma = struct.unpack_from('<I', b, 8)[0]
        if (zlib.adler32(b[12:]) & 0xffffffff) != suma:
            problemas.append("%s tiene la suma de control mal" % d)
    except Exception as e:
        problemas.append("%s no se pudo leer: %s" % (d, e))
em("DEX_PROBLEMAS", " | ".join(problemas) if problemas else "ninguno")

# --- bibliotecas nativas
abis = sorted({n.split('/')[1] for n in nombres if n.startswith('lib/') and n.count('/') >= 2})
em("ABIS", ",".join(abis))

# --- llaves y contrasenas
PATRONES_DUROS = [
    (rb'-----BEGIN [A-Z ]*PRIVATE KEY-----\s*[A-Za-z0-9+/=\s]{40,}', "llave privada escrita dentro"),
    (rb'AKIA[0-9A-Z]{16}', "llave de Amazon AWS"),
    (rb'sk_live_[0-9A-Za-z]{20,}', "llave secreta de Stripe"),
    (rb'ghp_[0-9A-Za-z]{36}', "token de GitHub"),
    (rb'xox[baprs]-[0-9A-Za-z-]{10,}', "token de Slack"),
]
PATRONES_AVISO = [
    (rb'-----BEGIN [A-Z ]*PRIVATE KEY-----', "solo el texto del encabezado PEM (suele ser una libreria, no una llave)"),
    (rb'AIza[0-9A-Za-z_\-]{35}', "llave de Google/Firebase (normal en apps con Firebase; en Google Cloud debe estar restringida a tu paquete y tu firma)"),
    (rb'(storePassword|keyPassword|keystore\.password)\s*[=:]\s*\S+', "nombre de contrasena de keystore"),
    (rb'jdbc:[a-z]+://[^\s"\']*password=', "cadena de conexion con contrasena"),
    (rb'(?i)password\s*[=:]\s*["\'][^"\']{4,}["\']', "posible contrasena escrita"),
]
NOMBRES_LLAVE = re.compile(r'(^|/)\.?(id_rsa|id_dsa|id_ecdsa)(\.|$)|\.(jks|keystore|bks|p12|pfx|pem|key|der)$|keystore\.properties$|google-services\.json$', re.I)
extensiones_texto = re.compile(r'\.(xml|json|properties|txt|html|js|css|yml|yaml|cfg|ini|conf)$', re.I)

hallazgos = []
for n in nombres:
    if NOMBRES_LLAVE.search(n):
        hallazgos.append(("duro", n, "archivo con pinta de llave o credencial"))
for n in nombres:
    if n.endswith('/'): continue
    if not (re.match(r'classes\d*\.dex$', n) or n == 'resources.arsc' or n.startswith('assets/') or extensiones_texto.search(n)):
        continue
    try:
        if z.getinfo(n).file_size > 8*1024*1024: continue
        b = z.read(n)
    except Exception:
        continue
    for pat, desc in PATRONES_DUROS:
        if re.search(pat, b, re.S):
            hallazgos.append(("duro", n, desc))
            break
    else:
        for pat, desc in PATRONES_AVISO:
            if re.search(pat, b):
                hallazgos.append(("aviso", n, desc))
                break
for tipo, donde, desc in hallazgos[:40]:
    ls("LLAVE", tipo, donde, desc)
em("LLAVE_TOTAL", len(hallazgos))

# --- clases y textos esperados
buscables = [(n, z.read(n)) for n in nombres
             if re.match(r'classes\d*\.dex$', n) or n == 'resources.arsc'
             or (n.startswith('assets/') and extensiones_texto.search(n))]
for tok in tokens:
    tb = tok.encode('utf-8')
    tb16 = tok.encode('utf-16-le')
    donde = ""
    for n, b in buscables:
        if tb in b or tb16 in b:
            donde = n; break
    ls("TOKEN", tok, "si" if donde else "no", donde or "-")

print("\n".join(salida))
PYFIN
fi

# ---------------------------------------------------------------------------
# Leer los datos que saco python
# ---------------------------------------------------------------------------
dato() { printf '%s\n' "$DATOS" | grep -m1 "^$1=" | cut -d= -f2- ; }
lista() { printf '%s\n' "$DATOS" | grep "^$1|" ; }

if [ -n "$PY" ]; then
  DATOS="$(python3 "$PY" "$APK_ABS" $CLASES_ESPERADAS $TEXTOS_ESPERADOS 2>/dev/null)"
else
  DATOS=""
fi

ERROR_PY="$(dato ERROR)"
if [ -n "$ERROR_PY" ]; then
  di ""
  di "${C_AV}python3 no pudo abrir el APK: $ERROR_PY${C_FIN}"
fi

# ---------------------------------------------------------------------------
# Chequeo 3: el zip esta sano
# ---------------------------------------------------------------------------
PROB_ZIP=""
COMO_ZIP=""
if command -v unzip >/dev/null 2>&1; then
  SALIDA_UNZIP="$(unzip -tqq "$APK" 2>&1)"
  COMO_ZIP="unzip -t"
  if [ -n "$SALIDA_UNZIP" ]; then
    PROB_ZIP="unzip -t encontro problemas:
$(printf '%s' "$SALIDA_UNZIP" | head -6)"
  fi
fi
CRC="$(dato ZIP_CRC)"
if [ -n "$CRC" ] && [ "$CRC" != "ok" ]; then
  PROB_ZIP="$PROB_ZIP
Una entrada del zip no pasa su revision de CRC: ${CRC#mal:}"
  COMO_ZIP="$COMO_ZIP y con python3"
elif [ -n "$CRC" ]; then
  COMO_ZIP="$COMO_ZIP y con python3"
fi
FALTAN_ZIP="$(dato ZIP_FALTAN)"
if [ -n "$FALTAN_ZIP" ] && [ "$FALTAN_ZIP" != "ninguna" ]; then
  PROB_ZIP="$PROB_ZIP
Falta dentro del APK: $FALTAN_ZIP"
fi
RAROS_ZIP="$(dato ZIP_RAROS)"

if [ -z "$COMO_ZIP" ]; then
  chk 3 "El zip esta sano" "NO SE PUDO" "No hay unzip ni python3 para revisarlo."
elif [ -n "$PROB_ZIP" ]; then
  chk 3 "El zip esta sano" "NO PASA" "$PROB_ZIP"
elif [ "${RAROS_ZIP:-0}" != "0" ]; then
  chk 3 "El zip esta sano" "AVISO" "Se abrio bien, pero trae $RAROS_ZIP entrada(s) con ruta rara (empiezan con / o traen ..)."
else
  chk 3 "El zip esta sano" "PASA" "Revisado con $COMO_ZIP: sin errores, y estan AndroidManifest.xml, classes.dex y resources.arsc."
fi

# ---------------------------------------------------------------------------
# Chequeo 4: la firma
# ---------------------------------------------------------------------------
FIRMA_REAL="$(dato FIRMA_CERT_SHA256)"
FIRMA_ESQUEMAS="$(dato FIRMA_ESQUEMAS)"
FIRMA_SUJETO="$(dato FIRMA_SUJETO)"
FIRMA_HASTA="$(dato FIRMA_HASTA)"
FIRMA_DEBUG="$(dato FIRMA_DEBUG)"

norm_huella() { printf '%s' "$1" | tr -d ':[:space:]' | tr 'A-F' 'a-f' ; }
firma_bonita() { printf '%s' "$1" | tr -d ':' | tr 'a-f' 'A-F' | sed 's/../&:/g; s/:$//' ; }

if [ -z "$PY" ]; then
  chk 4 "La firma es la misma de siempre" "NO SE PUDO" "Falta python3. Instalalo con: pkg install python"
elif [ -z "$FIRMA_REAL" ]; then
  chk 4 "La firma es la misma de siempre" "NO PASA" "El APK va SIN FIRMAR. Android no lo va a instalar, y no se puede comprobar que sea tuyo."
else
  DET="Certificado: $(firma_bonita "$FIRMA_REAL")
Esquemas:   $FIRMA_ESQUEMAS"
  [ -n "$FIRMA_SUJETO" ] && DET="$DET
Nombre:     $FIRMA_SUJETO"
  [ -n "$FIRMA_HASTA" ] && DET="$DET
Vence:      $FIRMA_HASTA (a Android no le importa la fecha para instalar)"
  if [ "$FIRMA_DEBUG" = "si" ]; then
    chk 4 "La firma es la misma de siempre" "NO PASA" "$DET
Esta firmado con la llave de DEPURACION de Android, no con la tuya. No lo instales encima de la app buena."
  elif [ -z "$FIRMA_ESPERADA" ]; then
    chk 4 "La firma es la misma de siempre" "SIN REFERENCIA" "$DET
No hay huella de referencia: guarda esta con --registrar o pasala con --firma."
  elif [ "$(norm_huella "$FIRMA_REAL")" = "$(norm_huella "$FIRMA_ESPERADA")" ]; then
    chk 4 "La firma es la misma de siempre" "PASA" "$DET
Igual a la de siempre. Se instala encima de la version que ya tienes."
  else
    chk 4 "La firma es la misma de siempre" "NO PASA" "$DET
La de siempre es: $(firma_bonita "$FIRMA_ESPERADA")
Si la firma cambia, Android no deja instalar encima: hay que desinstalar y se pierden los datos."
  fi
fi

# ---------------------------------------------------------------------------
# Chequeo 5: paquete, versionCode y version
# ---------------------------------------------------------------------------
PAQUETE="$(dato PAQUETE)"
VCODE="$(dato VERSION_CODE)"
VNAME="$(dato VERSION_NAME)"
MIN_SDK="$(dato MIN_SDK)"
TARGET_SDK="$(dato TARGET_SDK)"
DEBUGGABLE="$(dato DEBUGGABLE)"

if [ -z "$PY" ]; then
  chk 5 "El paquete y la version son los que dicen" "NO SE PUDO" "Falta python3."
elif [ -z "$PAQUETE" ]; then
  chk 5 "El paquete y la version son los que dicen" "NO PASA" "No pude leer AndroidManifest.xml: $(dato MANIFIESTO_ERROR)"
else
  DET="Paquete:     $PAQUETE
versionCode: $VCODE
versionName: $VNAME
minSdk $MIN_SDK / targetSdk $TARGET_SDK"
  ESTADO="PASA"
  PROBLEMA=""
  if [ -n "$PAQUETE_ESPERADO" ] && [ "$PAQUETE" != "$PAQUETE_ESPERADO" ]; then
    ESTADO="NO PASA"; PROBLEMA="$PROBLEMA
El paquete esperado era $PAQUETE_ESPERADO."
  fi
  # el numero del nombre del archivo (MensajesNegocio-63.apk -> 63)
  NUM_ARCHIVO="$(printf '%s' "$NOMBRE_APK" | sed -n 's/.*[-_]\([0-9]\{1,8\}\)\.apk$/\1/p')"
  if [ -n "$NUM_ARCHIVO" ]; then
    case "$VNAME" in
      *"$NUM_ARCHIVO"*) : ;;
      *) ESTADO="AVISO"; PROBLEMA="$PROBLEMA
El archivo se llama ...-$NUM_ARCHIVO.apk pero el APK dice versionName $VNAME." ;;
    esac
  fi
  if [ -n "$VERSION_CODE_ESPERADO" ] && [ "$VCODE" != "$VERSION_CODE_ESPERADO" ]; then
    ESTADO="NO PASA"; PROBLEMA="$PROBLEMA
El versionCode esperado era $VERSION_CODE_ESPERADO."
  fi
  if [ -n "$VERSION_NAME_ESPERADO" ] && [ "$VNAME" != "$VERSION_NAME_ESPERADO" ]; then
    ESTADO="NO PASA"; PROBLEMA="$PROBLEMA
La version esperada era $VERSION_NAME_ESPERADO."
  fi
  [ -n "$PROBLEMA" ] && DET="$DET$PROBLEMA"
  chk 5 "El paquete y la version son los que dicen" "$ESTADO" "$DET"
fi

# ---------------------------------------------------------------------------
# Chequeo 6: los dex estan enteros
# ---------------------------------------------------------------------------
if [ -z "$PY" ]; then
  chk 6 "Los archivos dex estan enteros" "NO SE PUDO" "Falta python3."
else
  N_DEX="$(dato DEX_ARCHIVOS)"
  PROB_DEX="$(dato DEX_PROBLEMAS)"
  if [ "${N_DEX:-0}" = "0" ]; then
    chk 6 "Los archivos dex estan enteros" "NO PASA" "No hay ningun classes.dex: la app no tiene codigo."
  elif [ "$PROB_DEX" = "ninguno" ]; then
    chk 6 "Los archivos dex estan enteros" "PASA" "$N_DEX archivo(s) dex, con su tamano y su suma de control correctos."
  else
    chk 6 "Los archivos dex estan enteros" "NO PASA" "$PROB_DEX"
  fi
fi

# ---------------------------------------------------------------------------
# Chequeo 7: llaves y contrasenas
# ---------------------------------------------------------------------------
if [ -z "$PY" ]; then
  chk 7 "No trae llaves ni contrasenas dentro" "NO SE PUDO" "Falta python3."
else
  DURAS="$(lista LLAVE | grep '|duro|' | cut -d'|' -f3- | sed 's/|/: /')"
  SUAVES="$(lista LLAVE | grep '|aviso|' | cut -d'|' -f3- | sed 's/|/: /')"
  N_DURAS="$(printf '%s\n' "$DURAS" | grep -c . )"
  N_SUAVES="$(printf '%s\n' "$SUAVES" | grep -c . )"
  if [ "${N_DURAS:-0}" -gt 0 ]; then
    chk 7 "No trae llaves ni contrasenas dentro" "NO PASA" "Encontre credenciales de verdad:
$(printf '%s' "$DURAS" | head -10)"
  elif [ "${N_SUAVES:-0}" -gt 0 ]; then
    chk 7 "No trae llaves ni contrasenas dentro" "AVISO" "Nada que sea una llave privada, pero mira esto:
$(printf '%s' "$SUAVES" | head -10)
Cada renglon dice que se encontro y donde. Si no lo reconoces, no es tuyo: preguntale a quien hizo el build."
  else
    chk 7 "No trae llaves ni contrasenas dentro" "PASA" "Ni archivos de llave, ni llaves privadas, ni contrasenas escritas. (Busqueda por patron: si no encuentra nada, no prueba que este limpio del todo.)"
  fi
fi

# ---------------------------------------------------------------------------
# Chequeo 8: clases y textos esperados
# ---------------------------------------------------------------------------
if [ -z "$PY" ]; then
  chk 8 "Las clases y los textos esperados estan dentro" "NO SE PUDO" "Falta python3."
else
  TOKENS="$(lista TOKEN)"
  FALTAN_TOK="$(printf '%s' "$TOKENS" | grep '|no|' | cut -d'|' -f2 | tr '\n' ' ' | sed 's/ *$//')"
  HAY_TOK="$(printf '%s\n' "$TOKENS" | grep -c '|si|')"
  N_TOK="$(printf '%s\n' "$TOKENS" | grep -c . )"
  if [ "${N_TOK:-0}" = "0" ]; then
    chk 8 "Las clases y los textos esperados estan dentro" "SIN REFERENCIA" "No hay lista de clases ni textos que buscar."
  elif [ -z "$FALTAN_TOK" ]; then
    chk 8 "Las clases y los textos esperados estan dentro" "PASA" "Estan las $N_TOK: $(printf '%s' "$TOKENS" | cut -d'|' -f2 | tr '\n' ' ' | sed 's/ *$//')"
  else
    chk 8 "Las clases y los textos esperados estan dentro" "NO PASA" "Faltan dentro del APK: $FALTAN_TOK
Estan: $HAY_TOK de $N_TOK.
Ojo: si el nombre cambio a proposito, actualiza la lista en doctor-sam.conf."
  fi
fi

# ---------------------------------------------------------------------------
# Datos informativos (no llevan veredicto)
# ---------------------------------------------------------------------------
ABIS="$(dato ABIS)"
N_PERM="$(lista PERMISO | sed '/^$/d' | wc -l | tr -d ' ')"
ETIQUETA="$(dato ETIQUETA)"
titulo "DATOS DEL APK (informativos)"
di "  Tamano:        $(du -h "$APK" 2>/dev/null | cut -f1) ($TAMANO bytes)"
di "  Arquitecturas: ${ABIS:-?}"
di "  Permisos:      ${N_PERM:-?}"
if [ "${DEBUGGABLE:-0}" != "0" ] && [ -n "${DEBUGGABLE:-}" ]; then
  di "  ${C_AV}debuggable=true: cualquiera con el telefono puede engancharse a la app.${C_FIN}"
fi
if [ -n "$ETIQUETA" ]; then di "  Nombre visible: $ETIQUETA"; fi

# ---------------------------------------------------------------------------
# Resumen
# ---------------------------------------------------------------------------
titulo "RESUMEN"
di "  PASA:            $N_OK"
di "  NO PASA:         $N_NO"
di "  AVISO:           $N_AV"
di "  SIN REFERENCIA:  $N_SR"
di "  NO SE PUDO:      $N_NP"
di ""
if [ "$N_NO" -gt 0 ]; then
  di "  ${C_NO}VEREDICTO: NO PASA${C_FIN} - hay $N_NO en rojo. Arriba esta cual es y por que."
elif [ "$N_NP" -gt 0 ]; then
  di "  ${C_AV}VEREDICTO: INCOMPLETA${C_FIN} - no salio nada mal en lo que se pudo revisar, pero faltaron $N_NP (mira los NO SE PUDO)."
elif [ "$N_SR" -gt 0 ]; then
  di "  ${C_OK}VEREDICTO: PASA, CON DUDAS${C_FIN} - todo lo que se pudo comparar esta bien; hay $N_SR dato(s) sin referencia para comparar."
elif [ "$N_AV" -gt 0 ]; then
  di "  ${C_OK}VEREDICTO: PASA, CON AVISOS${C_FIN} - nada esta en rojo; los avisos de arriba son para que los mires."
else
  di "  ${C_OK}VEREDICTO: PASA${C_FIN} - nada de lo que se puede comprobar en el telefono salio mal."
fi
di ""
di "${C_GR}Lo que este script NO comprueba, y no se puede fingir desde el telefono:"
di "  - que la app abra y funcione (eso es con el telefono en la mano);"
di "  - que el codigo tenga lo que la lista de verificacion pide (eso necesita el arbol del proyecto);"
di "  - que la firma sea de verdad la tuya (aqui se compara con la huella que ya conocemos);"
di "  - que el APK no este manipulado de forma que el zip siga sano (para eso, MobSF o VirusTotal).${C_FIN}"

# ---------------------------------------------------------------------------
# Archivo de reporte
# ---------------------------------------------------------------------------
if [ "$ESCRIBIR_REPORTE" = "1" ]; then
  SEGURO="$(printf '%s' "${NOMBRE_APK%.apk}" | tr -c 'A-Za-z0-9._-' '_')"
  REPORTE_PATH="$(pwd)/revision-${SEGURO}-$(date '+%Y%m%d-%H%M').txt"
  printf '%s' "$REPORTE" | sed 's/\x1b\[[0-9;]*m//g' > "$REPORTE_PATH" 2>/dev/null && \
    printf '\nReporte guardado en: %s\n' "$REPORTE_PATH"
fi

# ---------------------------------------------------------------------------
# Guardar referencias
# ---------------------------------------------------------------------------
if [ "$HACER_REGISTRO" = "1" ]; then
  CONF_OUT="$AQUI/doctor-sam.conf"
  {
    echo "# Referencias de doctor-sam.sh - generado el $FECHA_HOY"
    echo "# Este APK: $NOMBRE_APK"
    echo "# Lo que NO cambia de una version a otra:"
    echo "FIRMA_ESPERADA=\"${FIRMA_REAL:+$(firma_bonita "$FIRMA_REAL")}\""
    echo "PAQUETE_ESPERADO=\"$PAQUETE\""
    echo "CLASES_ESPERADAS=\"$CLASES_ESPERADAS\""
    echo "TEXTOS_ESPERADOS=\"$TEXTOS_ESPERADOS\""
    echo "MANIFIESTO_URL=\"$MANIFIESTO_URL\""
    echo "TAMANO_MIN=\"$TAMANO_MIN\""
    echo "# Lo que SI cambia en cada version. Descomenta solo para revisar ESTE APK:"
    echo "# VERSION_CODE_ESPERADO=\"$VCODE\""
    echo "# VERSION_NAME_ESPERADO=\"$VNAME\""
    echo "# SHA256_ESPERADO=\"$SHA_REAL\""
  } > "$CONF_OUT"
  printf '\nReferencias guardadas en: %s\n' "$CONF_OUT"
  printf 'El sha256 y el versionCode quedaron comentados a proposito: cambian en cada
'
  printf 'version. Para revisar un APK en concreto, descomentalos o pasalos con --sha256.
'
fi

[ -n "$PY" ] && rm -rf "$TMPD" 2>/dev/null

[ "$N_NO" -gt 0 ] && exit 1
exit 0
