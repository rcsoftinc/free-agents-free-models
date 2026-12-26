# free-agents-free-models

[![tests](https://github.com/rcsoftinc/free-agents-free-models/actions/workflows/tests.yml/badge.svg)](https://github.com/rcsoftinc/free-agents-free-models/actions/workflows/tests.yml)

Haz trabajo real de programación con **modelos gratuitos** a través de múltiples agentes CLI (opencode, kilo, hermes, copilot, cursor, agy, pi) sin que un límite de tasa te detenga nunca, y sin que dos trabajadores compitan por la misma clave API.

[English](README.md) | [Español](README.es.md)

## ¿Qué es?

Una capa de planificación que convierte modelos de IA gratuitos en líneas de construcción paralelas. La idea central: **un bucket es una billetera — un par `(proveedor, credencial)` — y la billetera es la unidad de límite de tasa, por lo tanto la unidad de planificación.**

Dale a cada agente una clave API gratuita diferente, y obtienes más carriles. opencode, kilo y hermes incluyen sus propios modelos gratuitos, y cada uno acepta claves de puerta de enlace adicionales. Cada credencial distinta es una cuota independiente que puedes ejecutar en paralelo.

La unidad de planificación es la **credencial**, no el agente:
- **Claves diferentes → verdadero paralelismo.** Dos agentes con claves diferentes son dos carriles incluso ejecutando el mismo modelo.
- **La misma clave en dos agentes es UN SOLO carril.** Ejecutar ambos no va más rápido — compite contra sí mismo por el límite de esa clave. La herramienta lo detecta automáticamente y lo marca como una billetera compartida.

## Entorno

**Linux y macOS** funcionan de forma nativa. **Windows requiere WSL2** — todos los agentes (opencode, kilo, hermes, pi, copilot, cursor, agy) deben instalarse dentro del entorno WSL, y `.free-agents` se ejecuta desde allí. La herramienta es shell pura — no existe una versión nativa para Windows.

Dentro de WSL:
- Usa una distribución Ubuntu o Debian
- Instala Node.js 18+ y Python 3.11+
- Todos los agentes van en `/usr/local/nodejs/bin/` o `~/.local/bin/`
- El registro en `~/.local/state/free-agents` es nativo de WSL

Puedes lanzar ejecuciones desde PowerShell de Windows o VS Code Remote — pero los agentes y el binario `fa` viven en Linux.

## Cómo funciona

Trabajas dentro del TUI de un agente como siempre. La diferencia es que el agente tiene acceso a carriles paralelos y decide cuándo usarlos.

> **¿Primera vez?** [`docs/WALKTHROUGH.md`](docs/WALKTHROUGH.md) (en inglés) cuenta el flujo completo como una historia corta: un proyecto pequeño, desde `mkdir` hasta producción, desde la silla del director - cada prompt, decisión y verificación en el camino.

### Paso 1: Abre tu TUI

Abre cualquier agente soportado (opencode, kilo, hermes, pi, agy, copilot, cursor). Usa tmux o herdr para ver múltiples ventanas a la vez — esta es la configuración recomendada porque verás a los trabajadores lanzarse en sus propias ventanas.

### Paso 2: Pega el prompt del coordinador

Pega `.free-agents/prompts/coordinator.md` en el TUI al inicio de una sesión. El agente lo lee, ejecuta `fa doctor` para verificar la máquina, y desde ese momento es el coordinador — decide qué construir, cuándo dividir el trabajo, y cómo enviarlo.

### Paso 3: Trabaja normalmente

Háblale al agente. Pídele que construya algo, investigue algo, arregle algo. El agente elige el modo:
- **Tarea pequeña** → la hace directamente en tu TUI
- **Cualquier cosa más lenta que una respuesta** → escribe una especificación, nombrando los archivos que el trabajador debe leer, y la corre en segundo plano (`--detach`), y vuelve contigo de inmediato - puedes seguir preguntándole cosas mientras el trabajo corre
- **Construcción de múltiples partes** → escribe el grafo de tareas y lo envía en segundo plano, en paralelo entre tus carriles donde las piezas son independientes

Al inicio de cada respuesta revisa `fa jobs --news`, y cuando un trabajo terminó lee `fa review`, revisa el diff y las pruebas, responde lo que preguntó un trabajador (o te trae la pregunta cuando solo tú puedes responderla), y te dice qué aterrizó. Ese es el **modo director** del prompt del coordinador: tú decides, él sigue disponible. Pídele que trabaje en primer plano cuando prefieras esperar.

### Paso 4: Monitorea (opcional)

Abre otra terminal y ejecuta `fa status` para ver qué está corriendo: el progreso de las tareas, más los trabajos en segundo plano; `fa jobs --follow <id>` transmite el log de un trabajo hasta que termina. Dentro de [herdr](https://herdr.dev), cada trabajo en segundo plano abre su propio panel junto al del coordinador, así que ni siquiera necesitas la otra terminal (ver Trabajo en segundo plano más abajo).

Cuando termina, el coordinador imprime un reporte de salida: qué aterrizó y dónde, estado de verificación, trabajo restante y cualquier pregunta que te espera. `fa review` lo vuelve a mostrar después, tarea por tarea.

## Guía Visual

### 1. ¿Qué es un carril?

Un carril es una billetera — un par `(proveedor, credencial)`. La billetera es la unidad de límite de tasa, por lo tanto la unidad de planificación.

```
┌─────────────────────────────────────────────────────────────┐
│  CARRIL = una billetera = un par (proveedor, credencial)   │
├─────────────────────────────────────────────────────────────┤
│                                                             │
│  ┌──────────────┐    ┌──────────────┐    ┌──────────────┐  │
│  │  Credencial  │    │   Modelos    │    │    Salud     │  │
│  │              │    │              │    │              │  │
│  │  proveedor:  │───▶│  modelo_a    │    │  estado: ok  │  │
│  │  openrouter  │    │  modelo_b    │    │  fallos: 0   │  │
│  │  fp: 845a..  │    │  modelo_c    │    │  enfriam.: - │  │
│  └──────────────┘    └──────────────┘    └──────────────┘  │
│                                                             │
│  Claves diferentes = carriles diferentes = verdadero paralelismo  │
│  Misma clave en dos agentes = UN SOLO carril = compiten │
└─────────────────────────────────────────────────────────────┘
```

#### Colapso de credencial

```
  hermes ──▶ nous:9162a7f63a81 ──┐
                                 ├──▶ MISMO CARRIL (una billetera)
  opencode ──▶ nous:9162a7f63a81 ─┘

  opencode ──▶ openrouter:845a3f963b8a ──┐
                                          ├──▶ CARRILES DIFERENTES (paralelo)
  pi ──▶ openrouter:131083dc00f2 ────────┘
```

### 2. ¿Qué pasa cuando ejecutas una tarea?

```
  ┌─────────┐
  │  fa run │
  │ "tarea" │
  └────┬────┘
       │
       ▼
  ┌──────────────┐     ┌──────────────┐
  │  PLANIFICAR  │────▶│  Tarea spec  │
  │  meta→spec   │     │  + lista read│
  └──────┬───────┘     │  + decisiones│
         │             └──────────────┘
         ▼
  ┌──────────────┐
  │  ENVIAR      │
  │  elegir carril│
  └──────┬───────┘
         │
         ▼
  ┌──────────────┐     ┌──────────────┐
  │  INVOCAR     │────▶│  El agente   │
  │  agente+model│     │  ejecuta     │
  └──────┬───────┘     └──────────────┘
         │
         ▼
  ┌──────────────┐
  │  CLASIFICAR  │
  │  salida      │
  └──────┬───────┘
         │
    ┌────┴────┐
    │         │
    ▼         ▼
┌───────┐ ┌───────┐
│  OK   │ │ FALLO │
└───┬───┘ └───┬───┘
    │         │
    │         ▼
    │    ┌──────────┐     ┌──────────────┐
    │    │  REINTENTO│────▶│  Mismo carril│
    │    │  mismo    │     │  mismo modelo│
    │    └────┬─────┘     └──────────────┘
    │         │
    │    ┌────┴────┐
    │    │         │
    │    ▼         ▼
    │ ┌───────┐ ┌──────────┐
    │ │  OK   │ │ AGOTADO  │
    │ └───────┘ └────┬─────┘
    │                │
    │                ▼
    │         ┌──────────────┐
    │         │  ALTERNATIVA │
    │         │  sig. carril │
    │         └──────┬───────┘
    │                │
    │           ┌────┴────┐
    │           │         │
    │           ▼         ▼
    │        ┌───────┐ ┌───────┐
    │        │  OK   │ │ FALLO │──▶ disyuntor
    │        └───────┘ └───────┘    (billetera enfriada)
    │
    ▼
┌──────────┐
│  LISTO   │
│  reporte │
└──────────┘
```

Además de OK y FALLO hay un tercer final: el trabajador **pregunta**. Una respuesta que termina con una línea `---QUESTION---` no es trabajo - no corre ninguna verificación sobre ella y no se culpa a su carril - y la tarea espera una respuesta (ver [Trabajo en segundo plano](#trabajo-en-segundo-plano-el-coordinador-sigue-disponible)).

### 3. ¿Cómo piensa el coordinador?

```
                    ┌─────────────────┐
                    │  fa orch run    │
                    │  tareas.json    │
                    └────────┬────────┘
                             │
                             ▼
                    ┌─────────────────┐
                    │  ¿Se divide?    │
                    │  ≥2 tareas,     │
                    │  archivos disj. │
                    └────────┬────────┘
                             │
                    ┌────────┴────────┐
                    │                 │
                   SÍ               NO
                    │                 │
                    ▼                 ▼
           ┌───────────────┐  ┌───────────────┐
           │  Carriles ≥ 2?│  │  TRABAJO      │
           │  fa lanes -v  │  │  DIRECTO      │
           └───────┬───────┘  │  (1 tarea)    │
                   │          └───────────────┘
           ┌───────┴───────┐
           │               │
          SÍ              NO
           │               │
           ▼               ▼
    ┌──────────────┐  ┌──────────────┐
    │  ENVIAR      │  │  TRABAJO     │
    │  paralelo    │  │  DIRECTO     │
    │  + aislamiento│ │  (1 carril)  │
    └──────┬───────┘  └──────────────┘
           │
           ▼
    ┌──────────────┐
    │  POR TAREA:  │
    │  elegir      │
    │  por ranking │
    │  + salud     │
    └──────┬───────┘
           │
           ▼
    ┌──────────────┐
    │  EJECUTAR    │
    │  agente +    │
    │  modelo      │
    └──────┬───────┘
           │
           ▼
    ┌──────────────┐
    │  VERIFICAR   │
    │  arch. existen│
    │  tests pasan │
    └──────┬───────┘
           │
    ┌──────┴──────┐
    │             │
  FALLO        OK
    │             │
    ▼             ▼
  ┌──────┐   ┌───────────┐
  │REINT.│   │  FUNDIR,  │
  │o ALT.│   │  revisar, │
  └──────┘   │  aterrizar│
             └───────────┘
```

### 4. Escenario: "Construir un dashboard React"

Con el estado real del registro (8 carriles, 163 modelos gratis):

```
┌─────────────────────────────────────────────────────────────────┐
│  REGISTRO: 8 carriles, 163 modelos gratis                      │
├─────────────────────────────────────────────────────────────────┤
│                                                                 │
│  opencode:zen             ── opencode    4 gratis (hospedado)   │
│  openrouter:845a3f963b8a  ── opencode   27 gratis (clave OR 1)  │
│  openrouter:131083dc00f2  ── pi         13 gratis (clave OR 2)  │
│  kilo:anon                ── kilo       23 gratis (sin clave)   │
│  nous:6b7db10dba77        ── hermes      7 gratis (clave Nous)  │
│  copilot:bbc7cfd0e9b0     ── copilot     1 (medido, último)     │
│  cursor:eca81fa11190      ── cursor      1 (medido, último)     │
│  antigravity:67da9cad9d70  ── agy        14 (medido, último)    │
│                                                                 │
└─────────────────────────────────────────────────────────────────┘

ESCENARIO: "Construir un dashboard React con tests"

┌─────────────────────────────────────────────────────────────────┐
│  PASO 1: PLANIFICAR                                             │
│  ┌─────────────┐  ┌─────────────┐  ┌─────────────┐             │
│  │ Tarea A: API│  │ Tarea B: UI │  │ Tarea C:Tests│            │
│  │ src/api.js  │  │ src/components│ │ src/tests/  │            │
│  │ deps: []    │  │ deps: [A]   │  │ deps: [A,B] │             │
│  └──────┬──────┘  └──────┬──────┘  └──────┬──────┘             │
│         │                │                │                     │
│         ▼                ▼                ▼                     │
│  ┌─────────────────────────────────────────────────────────┐   │
│  │  PASO 2: ENVIAR (paralelo donde sea posible)            │   │
│  │                                                         │   │
│  │  Tarea A ──▶ openrouter:131083dc00f2 (pi, 13 modelos)  │   │
│  │  Tarea B ──▶ opencode:zen (hospedado, sin credencial)  │   │
│  │  Tarea C ──▶ kilo:anon (23 modelos, sin clave)        │   │
│  │                                                         │   │
│  │  Las tres se ejecutan SIMULTÁNEAMENTE en billeteras    │   │
│  │  independientes                                         │   │
│  └─────────────────────────────────────────────────────────┘   │
│         │                                                       │
│         ▼                                                       │
│  ┌─────────────────────────────────────────────────────────┐   │
│  │  PASO 3: EJECUTAR                                       │   │
│  │                                                         │   │
│  │  pi ejecuta api.js ──────────────▶ ✓ éxito              │   │
│  │  opencode ejecuta components ────▶ ✓ éxito              │   │
│  │  kilo ejecuta tests ─────────────▶ ✗ fallo              │   │
│  │       │                                                 │   │
│  │       └──▶ ALTERNATIVA: nous:6b7db10dba77              │   │
│  │           hermes ejecuta tests ──▶ ✓ éxito              │   │
│  └─────────────────────────────────────────────────────────┘   │
│         │                                                       │
│         ▼                                                       │
│  ┌─────────────────────────────────────────────────────────┐   │
│  │  PASO 4: VERIFICAR Y REPORTAR                           │   │
│  │                                                         │   │
│  │  ✓ api.js existe, sintaxis OK                           │   │
│  │  ✓ components/ existe, sintaxis OK                      │   │
│  │  ✓ tests/ existe, sintaxis OK                           │   │
│  │                                                         │   │
│  │  Archivos cambiados: 12                                 │   │
│  │  Verificación: todo pasa                                │   │
│  │  Trabajo restante: ninguno                              │   │
│  └─────────────────────────────────────────────────────────┘   │
│                                                                 │
└─────────────────────────────────────────────────────────────────┘
```

### 5. Manejo de fallos: "Mantener todo corriendo pase lo que pase"

```
┌─────────────────────────────────────────────────────────────────┐
│  MODOS DE FALLO Y RESPUESTAS                                   │
├─────────────────────────────────────────────────────────────────┤
│                                                                 │
│  1. MODELO DEVUELVE BASURA                                     │
│     ┌──────────┐    ┌──────────┐    ┌──────────┐              │
│     │ clasificar│───▶│ REINTENTO│───▶│ mismo    │              │
│     │ = suave  │    │ mismo    │    │ carril   │              │
│     └──────────┘    │ carril   │    └──────────┘              │
│                     └──────────┘                                │
│                                                                 │
│  2. LÍMITE DE TASA (429)                                       │
│     ┌──────────┐    ┌──────────┐    ┌──────────┐              │
│     │ clasificar│───▶│ALTERNA-  │───▶│siguiente │              │
│     │ = 429    │    │TIVA      │    │sano      │              │
│     └──────────┘    │sig. carril│   └──────────┘              │
│                     └──────────┘                                │
│                                                                 │
│  3. CREDENCIAL MUERTA (401, facturación)                       │
│     ┌──────────┐    ┌──────────┐    ┌──────────┐              │
│     │ clasificar│───▶│ALTERNA-  │───▶│siguiente │              │
│     │ = auth   │    │TIVA      │    │carril    │              │
│     └──────────┘    │saltar    │    └──────────┘              │
│                     └──────────┘                                │
│                                                                 │
│  4. FALLOS CONSECUTIVOS                                        │
│     ┌──────────┐    ┌──────────┐    ┌──────────┐              │
│     │ 3 fallos │───▶│DISYUNTOR │───▶│CONGELAR  │              │
│     │ seguidos │    │          │    │billetera │              │
│     └──────────┘    └──────────┘    │ 15 min   │              │
│                                     └──────────┘              │
│                                                                 │
│  5. TODOS LOS CARRILES AGOTADOS                                │
│     ┌──────────┐    ┌──────────┐                               │
│     │ no hay   │───▶│ TAREA    │                               │
│     │ sanos    │    │ FALLA    │                               │
│     └──────────┘    └──────────┘                               │
│                                                                 │
└─────────────────────────────────────────────────────────────────┘
```

### 6. Carriles medidos: cuándo se usan

```
┌─────────────────────────────────────────────────────────────────┐
│  ORDEN DE SELECCIÓN DE CARRILES (modo auto)                    │
├─────────────────────────────────────────────────────────────────┤
│                                                                 │
│  1. Carriles gratis (ilimitados)                                │
│     ┌─────────────────────────────────────────────────────┐    │
│     │  kilo:anon, opencode:zen, openrouter:*, nous:*,     │    │
│     │  pi:*                                               │    │
│     └─────────────────────────────────────────────────────┘    │
│                                                                 │
│  2. Carriles medidos (agotables)                                │
│     ┌─────────────────────────────────────────────────────┐    │
│     │  copilot:bbc7cfd0e9b0 (200 créditos, renueva oct 1)│    │
│     │  cursor:eca81fa11190 (medido)                      │    │
│     │  antigravity:67da9cad9d70 (medido, semanal)         │    │
│     └─────────────────────────────────────────────────────┘    │
│                                                                 │
│  Los carriles medidos se intentan ÚLTIMOS, solo cuando todos    │
│  los gratis están ocupados, fríos o agotados. Copilot y cursor  │
│  no pueden facturarte: se detienen al acabarse los créditos y   │
│  renuevan mensualmente. agy tiene límites semanales, y su       │
│  página de precios no promete lo mismo.                         │
│                                                                 │
│  --no-metered  → omitir paso 2 completamente                  │
│  --allow-metered → forzar paso 2 aunque haya gratis disponibles│
│                                                                 │
└─────────────────────────────────────────────────────────────────┘
```

## Configuración (una vez)

```sh
cd mi-proyecto
gh repo clone rcsoftinc/free-agents-free-models .free-agents
.free-agents/setup.sh
```

Ese único script es toda la configuración: instala las dependencias del
sistema y los CLIs de agente que falten, aprovisiona credenciales donde
puede hacerlo con seguridad, te guía en el resto, y arranca el registro —
e imprime "Ready." solo cuando hay un carril que pueda tomar trabajo. En una
máquina nueva eso toma dos ejecuciones (abajo). Las tres subsecciones son lo
que hace, en detalle, no pasos separados que también debas ejecutar.

### Dependencias y CLIs de agente faltantes

`setup.sh` verifica las herramientas del sistema (jq, curl, flock, sqlite3,
timeout, git) e instala con apt las que falten. Para cada CLI de agente que no
encuentra (opencode, kilo, hermes, copilot, cursor, agy, pi) ofrece el script
de instalación del propio proveedor: la misma línea `curl -fsSL <url> | bash`
que da la página del proveedor, nombrada en `bin/lib/adapters/<agente>.sh`;
las siete líneas, y dónde deja cada una su binario, están en
[docs/SETUP.md](docs/SETUP.md#1-agent-clis). Use `FA_AUTO_INSTALL=1` para
omitir las preguntas (sin terminal donde preguntar, una pregunta vale por no):

```sh
FA_AUTO_INSTALL=1 .free-agents/setup.sh
```

Un CLI instalado así queda en el PATH durante el resto de esa ejecución y en
cada shell nuevo; el shell desde el que ejecutaste setup necesita la línea
`export PATH=...` que setup imprime al final.

herdr se ofrece de la misma forma, como opcional: dentro de él cada trabajo
tiene su pestaña, y fa funciona igual sin él. `FA_AUTO_INSTALL=1` lo deja
fuera salvo que también esté `FA_INSTALL_HERDR=1`, porque un espacio de
trabajo de terminal es una preferencia, no algo que fa necesite; `fa doctor`
anota si está.

**En una máquina nueva, setup toma dos ejecuciones.** La primera instala todo
y termina en `Not ready yet`, con la lista de agentes que no tienen una cuenta
detrás y el paso que le da una a cada uno: iniciar sesión es consentir, así
que nada lo hace por ti. Inicia sesión o pega las claves, y ejecútalo de
nuevo: la segunda ejecución encuentra las credenciales, construye con ellas el
registro de carriles (o refresca uno que quedó desactualizado) y termina en
`Ready.` Cada ejecución termina con el mismo veredicto, y su código de salida
lo dice también: 0 cuando un carril puede tomar trabajo, 1 cuando ninguno
puede, 3 cuando falta una herramienta del sistema; `setup.sh && ...` es seguro
en un script.

### Credenciales en una máquina nueva

Instalar los CLIs no es lo mismo que iniciar sesión en ellos. `setup.sh`
también maneja las credenciales, en dos niveles:

- **opencode, kilo, pi** no necesitan más que una clave de API en texto
  plano. Copia `keys.env.example` a `keys.env` (ignorado por git), pega una
  clave de OpenRouter **diferente** en cada línea que quieras usar — la
  misma clave dos veces es una sola billetera, no dos — y `setup.sh` escribe
  cada una directamente en el archivo de configuración propio de ese agente.
  Sin `keys.env`, no hay problema: este paso es un no-op silencioso.
- **copilot, cursor, agy, hermes** necesitan un inicio de sesión real de
  cuenta, algo que nada puede hacer de forma segura en tu nombre. `setup.sh`
  detecta quién ya inició sesión, ofrece el paso de login de cada uno de los
  restantes de forma interactiva, y — hayas iniciado sesión ahí mismo o lo
  hayas omitido — al final imprime un resumen de toda cuenta que sigue sin
  iniciar sesión, con el comando exacto para cada una, más qué ejecutar
  después: `.free-agents/setup.sh` o `fa bootstrap` de nuevo, para recoger
  lo que acabas de iniciar sesión.

Detalle completo, incluyendo el archivo exacto donde vive cada credencial y
por qué algunos de los comandos de login guiado están marcados como
"adivinanza sin verificar": `docs/SETUP.md`.

### Arranque del registro

En una máquina sin registro todavía, `setup.sh` ejecuta `fa bootstrap` por
sí mismo (~2 min, contacta a cada proveedor una vez para ver qué alcanzan
tus credenciales, no almacena secretos) e imprime tu número de carriles al
terminar — no necesitas ejecutarlo por separado. Omite esto con
`--no-bootstrap` si prefieres revisar credenciales primero y arrancar el
registro más tarde a mano.

**Una billetera puede quedar fuera.** Si ningún modelo de una billetera responde a
su sondeo, deja de contar como carril y no recibe tareas hasta que alguno responda.
`fa doctor` y `fa lanes -v` la nombran y repiten lo que dijo el proveedor, y el
coordinador te avisa. Un ajuste del proveedor que rechaza sus modelos gratuitos
("Allow free endpoints that train on request data" en opencode, la política de
datos de OpenRouter) se nombra como tal, con la línea que hay que atender:
actívalo y vuelve a sondear. El refresco diario la vuelve a comprobar; para
hacerlo antes, ejecuta `fa probe --bucket <id>` o pídeselo a tu coordinador.
Detalles (en inglés):
[When a wallet drops out](docs/SETUP.md#when-a-wallet-drops-out).

**Un carril perdido se dice, no solo se anota.** Cada billetera que te necesita
—su inicio de sesión rechazado, su cuota gastada, nada que responda, un ajuste
del proveedor en medio, o una credencial que el descubrimiento ya no encuentra—
es una línea `LOST` en `fa doctor` y en el registro del refresco, con la fecha
en que quedó fuera, lo que dijo el proveedor y qué hacer. Una billetera que
desaparece del descubrimiento se guarda como *gone* durante 14 días
(`FA_GONE_DAYS`), así que una llave que quitaste a propósito deja de
mencionarse. El coordinador también se entera entre sesiones: `fa jobs --news`,
que revisa en cada turno, dice `lane out:` la primera vez y `lane back:` cuando
el carril vuelve a funcionar, una vez cada uno. Doctor cuenta aparte los
carriles gratuitos y los medidos ("6 healthy lane(s) (3 free, 3 metered)") y
avisa cuando ningún carril gratuito funciona, porque las cuotas medidas se
acaban.

### Permisos

Apruebas el trabajo a nivel de tarea, a través del coordinador, y los trabajadores
nunca se detienen a preguntar por un comando. **No inicies herdr ni los agentes como
root:** cada trabajador y cada comando que ejecute también sería root. Los
trabajadores no pueden usar `sudo`, así que cuando un trabajo de verdad necesite root,
lo ejecutas tú, o el coordinador a partir de comandos exactos que permitas en sudoers.
Detalles (en inglés):
[Permissions](docs/SETUP.md#permissions-running-without-approving-every-command).

### Primera ejecución

Si `setup.sh` marcó alguna cuenta como sin iniciar sesión y la quieres,
inicia sesión ahora y vuelve a ejecutar `.free-agents/setup.sh` (su propio
resumen te lo indica). Si no, inicia tu agente preferido (opencode, kilo, hermes, pi, agy, copilot, cursor) y pásale el prompt del coordinator:

```
.free-agents/prompts/coordinator.md
```

El agente lo lee, ejecuta `fa doctor`, y se convierte en el coordinador — decide qué construir, cuándo dividir el trabajo y cómo despachar a través de tus carriles.

Cada agente aporta algo diferente más allá de su herramienta — diferente acceso a modelos, diferente semántica de contención, diferentes modos de fallo. Esto es lo que cada uno añade a tu grupo:

### opencode

Dos billeteras distintas. Primero, **modelos zen** — hospedados por opencode mismo, sin credencial necesaria, 4 modelos gratis (zen). Segundo, cualquier clave OpenRouter que configures, dándote acceso a 200+ modelos comunitarios. Opencode usa `--dir` para contención (aislamiento de proceso real), lo que lo convierte en uno de los carriles más seguros para trabajo paralelo. Su lista de modelos incluye tamaño de contexto y salida máxima, para que el planificador pueda emparejar la complejidad de la tarea con la capacidad del modelo.

### kilo

El **grupo no autenticado más grande** — 23 modelos gratis sin necesidad de clave. También acepta claves OpenRouter vía `kilo.jsonc`, así que puedes apilarlo con una clave diferente a la de opencode para duplicar tus carriles OpenRouter. Kilo usa `--dir` para contención. Sus modelos incluyen modalidad de salida (texto, audio, etc.), lo que ayuda al planificador a evitar enviar tareas de texto a modelos de audio. Cuidado: puede ser verboso — clasifica por patrones de salida, no por código de salida.

### hermes

El **generalista multi-proveedor**. Alcanza Nous, Kilo gateway, OpenRouter, y otros a través de un solo CLI — cada uno se convierte en un carril separado. Hermes es el único agente que lee señales gratis específicas del gateway (isFree, precio cero, sufijo `:free`), por lo que descubre modelos que otros pasan por alto. La contención es diferente: ignora `--dir`, así que fa usa redirección de `HOME` en su lugar. Sus tokens OAuth rotan cada hora — el registro huella digital del sujeto estable, no el token.

### pi

El **carril de OpenRouter**. Pi respaldado por OpenRouter lista cientos de modelos, y fa usa solo los `:free` (13 en la última revisión). Es un trabajador de propósito general fuerte: corre en el directorio de la tarea (no tiene `--add-dir`), invocación directa `--model` + `--print`, catálogo OpenRouter estándar con tamaños de contexto claros. Cuidado: los modelos `:batch` son un nivel de pago con descuento, no gratuito, así que el adaptador nunca los trata como gratis.

### agy (Antigravity)

El **carril de calidad Google** con 14 modelos (Gemini, Claude, GPT-OSS). Es medido: el nivel de $0 de Antigravity tiene límites semanales, así que se intenta último, y `agy` no publica un saldo que consultar. Usa Google OAuth — el adaptador huella digital del token de actualización (estable) así que la rotación de tokens no crea carriles duplicados. Usa `--add-dir` para contención. Útil cuando quieres modelos del ecosistema de Google sin manejar una clave API directamente. La bandera `--print` lo hace no interactivo y amigable con scripts.

### copilot

La **red de seguridad medida**. 200 créditos mensuales, renuevan mensualmente, `overage_permitted: false` — se detiene en lugar de facturar. Auto-enrutado (sin selector de modelo, un bucket con "auto"). Intentado último por defecto, solo cuando todos los carriles gratis están ocupados o fríos. Usa `--allow-all` + `--add-dir` para contención. Su fortaleza no es volumen sino fiabilidad — los modelos de GitHub tienden a ser bien probados y actualizados.

### cursor

El **segundo carril medido**, similar a copilot: auto-enrutado, asignación mensual agotable, intentado último. Reporta email de cuenta vía `cursor-agent status`. Usa `-f` para confiar en el directorio (se niega a ejecutar headless de otra manera). Como copilot, su valor es como fallback cuando los carriles gratis están agotados — no como trabajador principal.

## Roles de orquestación

Cuando el coordinador decide que una tarea se divide en piezas independientes, surgen tres roles conceptuales. Estos no están atados a agentes específicos — son sobre qué hace quién durante una ejecución.

### Coordinador (tú, en el TUI)

El agente con el que estás hablando. Decide qué construir, mantiene el trabajo pequeño para sí mismo, y envía las piezas sustanciales y auto-contenidas a los trabajadores.

Su trabajo es:
- **Mantener contexto** — tu sesión TUI tiene el proyecto y la conversación; un trabajador no tiene ninguno de los dos. Lo que toda tarea tiene que saber va una sola vez al registro de decisiones, `.orch/decisions.md`, que cada trabajador recibe entero; lo que necesita una sola tarea va en su prompt o en su lista `read`. Ten el registro en decisiones, una por línea: está en cada prompt, así que el inicio de una corrida dice su tamaño y avisa pasados ~1500 tokens (`FA_DECISIONS_WARN_TOKENS`).
- **Señalar, no pegar** — un trabajador trabaja en una copia del proyecto y puede abrir cualquier archivo, pero no sabe nada de la conversación. Nombra lo que tiene que leer primero en la lista `read` de la tarea (el código que extiende, el estilo que debe seguir, la especificación que implementa) y deja el prompt para lo que ningún archivo dice: la decisión, la interfaz, los casos límite, lo que no debe tocar. En un proyecto con git la copia es el último commit más lo que la corrida ya integró, nunca lo que no tiene commit, así que haz commit de lo que un trabajador tiene que ver: una ruta de `read` que solo está en tu directorio de trabajo se rechaza, con ese motivo.
- **Los requisitos viajan textuales** — los textos exactos, mensajes de error, formatos y ejemplos nunca se reescriben, se acortan ni se traducen en el camino a un trabajador. Van palabra por palabra, en su idioma, a un archivo con commit nombrado en `read`, un punto numerado cada uno, y el prompt los señala ("implementa S1-S4 de docs/specs/export.md"). Una paráfrasis pierde justo el detalle que busca una verificación: en [gentle-shell#1718](https://github.com/Gentleman-Programming/gentle-shell/pull/1718), una especificación de 73 líneas entregada en paráfrasis dejó fallando 13 de sus 26 verificaciones ocultas, y entregarla por referencia fue el arreglo.
- **Proteger la puerta** — solo dividir cuando 2+ tareas tienen conjuntos de archivos disjuntos Y 2+ carriles están disponibles. Con un carril, trabajar directamente es estrictamente mejor.
- **Mantener las cosas pequeñas** — arreglos de una línea, renombres, ajustes de config, archivos de pegamento cuestan más a un carril que a ti. Si escribir la especificación toma tanto como hacer el trabajo, haz el trabajo.
- **Responder lo que preguntan los trabajadores** — un trabajador que tendría que adivinar pregunta, y su tarea espera. Responde con lo que sabes (`fa answer <tarea> "<respuesta>"`, con `--all` cuando vale para todas las tareas), o llévale la pregunta al usuario cuando le toca a él decidir.
- **Registrar juicio** — la herramienta ve salidas, no intención. Cuando una especificación fue ambigua, una división causó una colisión, o un trabajador perdió el punto, escríbelo con `fa findings`. Esas observaciones se pierden cuando la sesión cierra.

### Trabajo en segundo plano: el coordinador sigue disponible

`fa run` y `fa dispatch` normalmente ocupan al coordinador hasta que el trabajo termina, y mientras tanto no puedes preguntarle nada. Agrega `--detach` y el mismo trabajo arranca en segundo plano; el comando regresa de inmediato con un id de trabajo, y la conversación vuelve a ser tuya.

```sh
fa run --detach "corrige el bug del parser descrito en ISSUE.md"   # una tarea, un trabajador
fa dispatch --detach                                                # el plan en .orch/tasks.json
fa dispatch --detach "agrega login con OAuth"                       # también lo planifica, en segundo plano
fa jobs                 # los trabajos en segundo plano del proyecto: running / done / FAILED / DIED
fa jobs j3              # un trabajo: estado, código de salida, las últimas líneas de su log
fa jobs --follow j3     # transmite su log hasta que termina
fa status               # progreso de las tareas, con los trabajos en segundo plano al final
fa review               # lo que hizo la última corrida: por tarea su final, modelo, verificación, commit, archivos
fa answer api "uuid4"   # responde la pregunta que hizo un trabajador en vez de adivinar (--all: para todas las tareas)
fa jobs --clean         # elimina los terminados
```

- **Los trabajadores comparten lo decidido, a través de ti.** Nunca hablan entre ellos - una CLI de un solo tiro no puede escuchar a mitad de camino, y un error dicho con seguridad se propagaría a cada trabajador que lo leyera. El contexto compartido lo llevan dos cosas:
  - **El registro de decisiones**, `.orch/decisions.md` (o `decisions:` en config.yaml): lo que vale para todas las tareas - nombres, formatos, interfaces, decisiones tomadas. fa lo pone, entero, en el prompt de cada trabajador: cada tarea, cada ronda de corrección, `fa run` y el planificador. Se lee de tu directorio de trabajo, así que una decisión que anotas llega a la tarea siguiente aunque haya una corrida en marcha. El coordinador es su único autor; tenlo en decisiones, una por línea.
  - **Preguntas.** Un trabajador que tendría que adivinar - la tarea se lee de dos maneras, contradice el código o una decisión, le falta algo - se detiene y termina su respuesta con una línea `---QUESTION---` y su pregunta, las opciones y la que elegiría. Esa respuesta no es trabajo: no corre ninguna verificación, no se culpa al carril, lo que cambió se guarda aparte como un parche, y la tarea espera - con lo que depende de ella - mientras el resto de la corrida sigue. `fa status` la muestra (`ASKED`), `fa jobs --news` dice que está esperando. `fa answer <tarea> "<respuesta>"` la responde: la tarea vuelve a correr con la pregunta y la respuesta, en la misma corrida si sigue en marcha, si no con `fa resume`. `--all` agrega además la respuesta al registro de decisiones, así una pregunta respondida una vez llega a todos los trabajadores. `ask: no` en config.yaml deja que los trabajadores decidan solos.
- **Cada corrida deja una revisión.** `fa review` imprime `.orch/results/_review.txt`, escrito al terminar una corrida: la rama en que construyó, cuánto confirmó y el `git diff` de todo, si aterrizó (o por qué no, con el `git merge`), la verificación del proyecto, y por tarea cómo terminó (hecha y por qué modelo, fallida y por qué, esperándote y por qué), si pasó su propia verificación, sus intentos, su commit con `git show <sha>` y los archivos que cambió, y lo que fa descartó o restauró. Un `fa run` termina con lo mismo para su único commit. Dice dónde mirar; leer el diff sigue siendo la revisión.

- **Dividir sigue siendo decisión de la puerta.** Un dispatch en segundo plano corre el plan sea cual sea su forma - una cadena simplemente corre una tarea a la vez - porque el objetivo no es velocidad sino mantener al coordinador disponible. Si se *paraleliza* lo sigue decidiendo la puerta: tareas realmente independientes en 2+ carriles.
- **Trabaja en su propia copia.** En un proyecto con git, cada corrida - un dispatch o un `fa run`, en primer plano o en segundo - construye en su propia rama, en su propio worktree bajo `.orch/worktrees/`, desde tu último commit, y nunca escribe en tu directorio de trabajo mientras corre. Al terminar **aterriza** en la rama desde la que empezó: un fast-forward, o un commit de merge cuando tu rama avanzó entretanto y git dice que las dos se unen sin conflicto. Si no - un conflicto, un cambio tuyo sin commit en un archivo que la corrida cambió, cambiaste de rama, la verificación del proyecto falla - no se toca nada tuyo: el trabajo espera en su rama, `fa status` dice por qué y `git merge <rama>` lo trae. Los trabajadores solo ven lo que tiene commit, así que haz commit primero de lo que tienen que leer. Sin git, sin ningún commit todavía o con `FA_IN_PLACE=1`, una corrida trabaja en tu directorio como antes.
- **Aun así, no toques sus archivos.** Un dispatch en segundo plano imprime los archivos que declara su plan. Si tú también editas uno, el aterrizaje se detiene en vez de mezclar los dos.
- **Una ejecución por proyecto.** Mientras un plan corre, un segundo `fa dispatch` o `fa resume` en ese proyecto se rechaza - dos ejecuciones repitiendo un mismo journal enviarían las mismas tareas dos veces. Los trabajos de `fa run --detach` son independientes y pueden correr lado a lado, un carril cada uno.
- **El coordinador conserva su propia billetera.** fa detecta bajo qué CLI de agente está corriendo (recorriendo hacia arriba su propio árbol de procesos) y mantiene a los trabajadores fuera de toda billetera que ese agente alcanza - si no, un trabajador y tu conversación compiten por el mismo límite de tasa, y el coordinador empieza a fallar a mitad de la construcción. `fa lanes -v` y `fa doctor` muestran qué se reserva; la puerta de dispatch cuenta solo los carriles restantes. Si la billetera del coordinador es el único carril, se comparte en vez de dejar el trabajo atascado. `FA_COORDINATOR=none` lo desactiva.
- **Dentro de herdr, cada trabajo tiene su pestaña.** Cuando fa corre dentro de un panel de herdr (`HERDR_ENV=1`), un trabajo en segundo plano abre una pestaña que sigue su log, sin quitarte el foco, y cada tarea de un `fa dispatch` abre la suya, con solo las líneas de esa tarea. Lo que imprime un agente aparece ahí mientras lo imprime, y cada pocos segundos fa añade el tiempo transcurrido y los archivos cambiados, que es todo lo que verás de una CLI que no imprime nada hasta terminar (pi, hermes). La pestaña y la barra lateral nombran al agente que trabaja ahí, `working` y luego `done` - o `blocked` cuando un trabajador hizo una pregunta y el trabajo espera tu respuesta - y una notificación dice cómo terminó un trabajo (con el sonido de atención de herdr si falla o si hay una pregunta). Esos nombres los pone fa: los agentes corren en segundo plano sin terminal, así que herdr no puede reconocerlos por sí mismo, y no puedes escribirles. La pestaña es solo una ventana: cerrarla no detiene nada, y que herdr esté caído o lento nunca hace fallar ni bloquea un trabajo (cada llamada tiene tiempo límite). `fa jobs --clean` cierra las pestañas de los trabajos terminados - solo las que abrió fa. `FA_HERDR=0` lo desactiva.
- **Sobrevive a quien lo lanzó.** Un trabajo corre en su propia sesión con su propio log, así que una CLI de agente que termina (o mata) una llamada de shell no se lo lleva. Un trabajo que muere de todos modos - la máquina se suspendió - aparece como `DIED`, nunca como corriendo.

El trabajo pequeño sigue siendo más rápido hacerlo directamente: un trabajador arranca en frío, en un modelo gratuito, sin esta conversación. Envía al segundo plano lo que de otro modo te tendría esperando.

### Trabajadores (agentes enviados)

Agentes de arranque frío que reciben una tarea escrita, la ejecutan en una copia del proyecto, y reportan de vuelta. No hablan contigo ni entre ellos y no ven otras tareas; cuando una tarea los obligaría a adivinar, le preguntan al coordinador en vez de adivinar.

Sus restricciones:
- **Los trabajadores nunca envían trabajo.** Cada agente que fa lanza queda marcado como trabajador (`FA_DEPTH`), y `fa run`, `fa dispatch`, `fa plan`, `fa resume` y todo lo demás que lanza agentes se rechaza dentro de uno (salida 6). Los trabajadores también leen AGENTS.md; sin esto, un trabajador que decidiera pasar su tarea a otro iniciaría otra capa de trabajadores. Siempre dos niveles: coordinador y trabajadores.
- **Sin estado compartido** — en un proyecto con git la corrida trabaja en un worktree propio, y las tareas que corren en paralelo reciben cada una su propio slot del pool (`--isolate`, que se activa solo para ellas); un trabajador no ve nada de los otros. Lo que comparten pasa por el coordinador: el registro de decisiones, los handoffs de las tareas de las que dependen, y las respuestas.
- **Sin conversación** — el trabajador nunca ve esta conversación. Su prompt, el registro de decisiones y su lista `read` son todo lo que sabe de lo que decidiste.
- **Lee lo que se le señala** — `"read": ["docs/spec.md", "src/util.js"]` en tasks.json lista los archivos que el trabajador de una tarea lee primero, desde su propia copia del proyecto; el prompt se lo dice y los nombra, sin pegar nada de ellos. Cada ruta tiene que estar dentro del proyecto y existir cuando la tarea empieza: ya en el proyecto, o en `files` de una tarea de la que depende (directamente o a través de otra; una carpeta cuenta cuando esa tarea escribe dentro de ella). Una que no es ninguna de las dos es un error de la especificación, así que `fa orch run` (también en seco) y `fa dispatch --detach` rechazan el plan antes de que arranque un solo agente, nombrando la tarea y la ruta, y `fa plan` rechaza un grafo del planificador que tenga una.
- **Archivos declarados son obligatorios** — tareas superpuestas nunca corren juntas. Los archivos se verifican después de la ejecución; archivos byte-identicos cuentan como no verificados.
- **Las pruebas siguen siendo las pruebas** — los archivos de solo lectura (`readonly:` en `.orch/config.yaml`, que un proyecto nuevo trae para sus carpetas de pruebas y de CI, más el `"readonly"` propio de una tarea) se copian antes de que corra un trabajador y se restauran después de cada una de sus llamadas, *antes* de cualquier verificación — así un trabajador ya no puede pasar su `verify` editando la prueba que falló. Se restauran desde esa copia, no desde git, así que tus propios cambios sin confirmar sobreviven. Una tarea sí puede escribir cualquier archivo que declare en `files`. `fa status` anota lo que se restauró (`fa findings` registra quién lo intentó) y lista lo que una tarea cambió **fuera** de sus archivos declarados: descartado - sin commit, así que nunca aterriza, y guardado como `.orch/results/<tarea>.undeclared.patch` - o, en un proyecto sin git, conservado en el sitio. `fa run` también aplica la lista del proyecto; `--writable ARCHIVO` exime un archivo.
- **Una tarea puede definir su propio "terminado"** — `"verify": "./gradlew test --tests '*Parser*'"` en tasks.json (o `fa run --verify "..."`) corre en el directorio de trabajo de la tarea cuando el trabajador reporta éxito, y solo la salida 0 cuenta. Un fallo vuelve al mismo trabajador, en el mismo carril, con la tarea completa y la salida del comando, hasta `--validate-rounds` revisiones; la clasificación aprende del resultado verificado, no de lo que dice el trabajador. Si sigue fallando pasadas sus revisiones y el orquestador la reintenta (`TASK_RETRIES`, 2 por defecto), el reintento sabe qué verificación falló en el intento anterior y cómo, y si los cambios de ese intento siguen en el directorio (en el sitio) o ya no están (un worktree aislado se reinicia antes); un primer intento no recibe nada de esto. `fa status` marca las tareas verificadas y muestra el comando que falló para que lo corras tú. Limita el comando a su tarea: en una ejecución en paralelo cada worktree tiene solo sus propios cambios.
- **El proyecto completo, verificado antes de que aterrice una ejecución** — `verify:` en `.orch/config.yaml` (por ejemplo `npm test`, `dotnet test`, `./gradlew test`) es la verificación propia del proyecto. El `verify` de cada tarea prueba esa tarea; dos tareas pueden pasar cada una el suyo y aun así romperse entre ellas. Por eso, cuando las tareas de una ejecución están hechas, fa corre esto en la rama de la ejecución - justo lo que aterrizaría - y si falla envía un trabajador a arreglarlo — con la salida de la verificación, los archivos de solo lectura protegidos, y la verificación misma como el `verify` de ese trabajador. Solo corre cuando algo nuevo se hizo desde la última vez. `fa status` muestra cómo terminó, y una verificación que nadie pudo arreglar hace fallar la ejecución y deja su trabajo esperando en su rama. `FA_PROJECT_FIX=0` informa sin arreglar.
- **Un checkout nuevo recibe lo que git no lleva** — `setup:` en `.orch/config.yaml` (digamos `npm ci`, `pip install -e .`, `dotnet restore`) corre una vez en cada árbol de trabajo nuevo antes de que corra tarea alguna ahí: el árbol de trabajo de la corrida, un slot del pool, un slot de `fa run`, y otra vez en cada uno cuando cambia la línea. Un worktree solo tiene lo que git lleva: un `.env` o un `node_modules` ignorados tienen que venir de `setup:` (por ejemplo `npm ci && ln -sf ../../../.env .env`). Lo que instala se conserva entre tareas (un slot con setup se restablece a HEAD conservando sus archivos ignorados), así que el `verify` de una tarea o la verificación del proyecto no fallan por una instalación que falta. Un setup que falla se informa (`fa status`) y las tareas corren igual; `FA_SETUP_TIMEOUT` (1800 s) lo acota.
- **La categoría importa** — las tareas declaran una categoría (`coding`, `reasoning`, `research`, `general`, `fast`). El planificador rastrea qué modelos tienen éxito por categoría y clasifica las elecciones futuras acordemente. Un modelo bueno para coding puede ser malo para investigación — la categoría mantiene esa señal separada.
- **La complejidad es contexto opcional, no una puerta (todavía)** — una tarea puede declarar `"complexity": "trivial" | "standard" | "substantial"`. `fa dispatch` la muestra (una pista cuando todas las tareas de un lote son triviales) pero aún no ramifica según ella; un modo real de envío por lotes para agrupar tareas triviales en un solo carril está en el roadmap, no construido.

### Trabajo que espera

Algunas tareas no pueden hacerse aún: necesitan credenciales que no tienes, un servicio que no está provisionado, o una decisión que solo tú puedes hacer. Márcalas con un campo `blocked` — nunca se envían, nunca se cuentan como fallos, y cualquier cosa que dependa de ellas espera con ellas. Cuando las desbloqueas, `fa resume` las recoge. El coordinador debería preguntar antes de asumir que algo está bloqueado.

Una tarea cuyo trabajador hizo una pregunta espera igual, sin que nadie la marque: no se vuelve a enviar, no es un fallo, y lo que depende de ella espera con ella, hasta `fa answer` (ver Trabajo en segundo plano, arriba).

### Handoffs

Las tareas que tienen dependientes pasan contexto hacia adelante mediante un bloque estructurado al final de su salida:

```
---HANDOFF---
decisions: <qué elegiste y por qué>
rejected: <alternativas consideradas y por qué fueron rechazadas>
open: <preguntas o decisiones que la siguiente tarea debe tomar>
```

Este bloque se da a las tareas que declararon esta como dependencia. Si una tarea no escribe nada, su dependiente recibe una línea fija de advertencia en vez de un vacío silencioso — "no se proveyó handoff, verifica la salida de esta dependencia directamente".

El handoff **no** es un resumen — no hay llamada de modelo extra, no se gasta un carril. El trabajador ya está generando salida; solo estructuramos su final.

Una tarea puede añadir una línea más — `result: <JSON de una línea>` — pero solo cuando algo río abajo realmente la necesita: una tarea dependiente que declare `"when": {"dep": "api", "path": ".decision", "equals": "yes"}` en su propia especificación solo pedirá esa línea, y solo correrá si el valor coincide. Un `when` insatisfecho **omite** la tarea (no es un fallo — cualquier cosa que dependa de la tarea omitida sigue su curso normal).

### Categorías de trabajo

El campo `category` en una tarea no es cosmético — maneja la selección de modelo:

| Categoría | Mejor para | Qué aprende el planificador |
|-----------|------------|---------------------------|
| **coding** | Implementación, funcionalidades, arreglos | Qué modelos escriben código correcto, respetan límites de archivos, siguen especificaciones |
| **reasoning** | Depuración, análisis de causa raíz, decisiones de diseño | Qué modelos razonan sobre compensaciones, rastrean lógica, explican claramente |
| **research** | Comparar opciones, evaluar enfoques, leer docs | Qué modelos sintetizan información, citan fuentes, evitan alucinación |
| **general** | Tareas mixtas que no encajan arriba | Calidad general del modelo en trabajo variado |
| **fast** | Consultas simples, formateo, ajustes de archivo único | Qué modelos son rápidos sin ser descuidados |

### Modos de proyecto

Qué pasa con el trabajo de una ejecución cuando sus tareas terminan, por proyecto (`mode:` en `.orch/config.yaml`):

| Modo | Qué pasa |
|------|----------|
| **strict** (default) | La corrida construye en su propia rama, `fa/<hora>`, con un commit por los archivos declarados de cada tarea, y aterriza en la rama que tenías activa — un fast-forward o un merge limpio — para que lo revises. Lo que no puede aterrizar se queda en su rama, con el motivo |
| **local** | Lo mismo; nunca toca un remoto |
| **push** | El trabajo va a una rama nueva, `fa/<hora>`, construida en su propio worktree, así que tu directorio de trabajo nunca se cambia ni se toca. Los archivos declarados de cada tarea se confirman ahí. fa la sube (nunca forzado), abre un pull request — en borrador si la verificación del proyecto falla — y espera las verificaciones que GitHub reporta. Una verificación que falla va a un trabajador con su log, hasta `FA_CI_FIX_ROUNDS` (2) veces. Un plan conserva su rama y su pull request mientras siga abierto — `fa resume`, o el mismo plan corrido otra vez, le agregan; un plan nuevo, o uno cuyo pull request se fusionó o cerró, empieza de nuevo |

El modo push necesita git, un remoto llamado `origin` y `gh` con sesión iniciada; sin ellos fa se niega a empezar. `base: <rama>` indica a dónde van los pull requests (por defecto: la rama activa). Con `automerge: true`, fa fusiona el pull request — pero solo trabajo que algo verificó: CI pasó, o no hay CI y la verificación del proyecto pasó. Intenta un merge commit, luego squash, luego rebase, lo que el repositorio permita; después haz `git pull` en tu proyecto para obtenerlo. En modo push, un archivo que una tarea escribió fuera de los declarados no se confirma, así que nunca llega a la rama (`fa status` lo lista). Toda espera tiene límite: `FA_CI_APPEAR` (120s para que aparezca una primera verificación; si no, "sin CI" — salvo cuando un workflow corre en pull requests: a ese se le espera, tarde lo que tarde GitHub en arrancarlo), `FA_CI_TIMEOUT` (3600s, y agotarlo nunca fusiona), consultando cada `FA_CI_POLL` (15s). Probado de punta a punta contra GitHub real: la tarea de un modelo gratuito, CI fallando por una regla que la tarea nunca mencionó, un segundo trabajador arreglándolo desde el log de CI, CI pasando, el pull request fusionado — en menos de tres minutos.

Se configura editando `.orch/config.yaml` directamente (no existe un comando `fa config`).

## Cómo se clasifican modelos y agentes

Cada envío recorre una cadena clasificada de candidatos `(billetera, modelo, agente)` —
qué billetera, qué modelo y a través de qué CLI enrutarlo. Nada está fijado de
antemano; todo se aprende de lo que realmente ha funcionado, por separado para
cada categoría de tarea, en dos ejes independientes:

**Clasificación de modelos.** Conteos de éxito/fallo por categoría, así un modelo
bueno en `coding` nunca se asume bueno en `reasoning`. Un modelo sin historial
todavía en una categoría cae de vuelta a una estimación de arranque en frío —
tamaño de contexto, un par de heurísticas de nombre, y una opinión semilla
opcional que puedes editar a mano o generar a partir de un leaderboard en
`data/model-seed.json` (ver su propia clave `_README` para el formato,
incluyendo overrides por categoría). En el momento en que existe evidencia real
para esa categoría, gana sin discusión — la estimación nunca vuelve a competir
con ella.

**Clasificación de agente/contenedor.** El mismo modelo, alcanzable a través de
dos CLIs distintos en una billetera (digamos, tanto opencode como kilo tienen
la misma clave de OpenRouter), también se clasifica entre ellos — y si el
contenedor mejor clasificado empieza a fallar, el siguiente intento cae
automáticamente al otro contenedor sobre la **misma** billetera y modelo,
antes de siquiera intentar un modelo o una billetera diferente.

**La evidencia se desvanece.** Cada conteo que lee la clasificación se reduce
a la mitad cada 30 días desde el día en que se escribió (`FA_HALF_LIFE_DAYS`;
`0` conserva totales de por vida), tanto al escribir un registro como al
leerlo, así que un modelo se juzga por su forma reciente. Los modelos gratuitos
cambian bajo el mismo nombre: un modelo degradado hace meses vuelve a un
arranque en frío en lugar de correr solo cuando todo lo que está por encima ha
fallado. Un desvanecimiento, nunca un reinicio. `fa profile` muestra los conteos
desvanecidos, porque son los que ve la clasificación.

Mira lo que la herramienta ha aprendido, sin gastar una petición:

```sh
fa rank coding      # la cadena completa de candidatos clasificados para una categoría
fa profile          # historial por contenedor y por modelo: aciertos/fallos y minutos de carril por acierto
```

Junto a cada tasa, `fa profile` muestra lo que costó cada acierto: los minutos
que un carril estuvo ocupado por cada intento que pasó sus comprobaciones, con
el tiempo de los intentos que no pasaron. En carriles gratuitos ese tiempo es el
recurso escaso, así que es el número que separa a dos modelos con la misma tasa
de aciertos. Se muestra; no entra en la clasificación.

Y si una meta de varias partes vale la pena dividirla entre carriles —
en lugar de que tú (o el agente) lo adivinen — es en sí misma una verificación
mecánica:

```sh
fa dispatch "meta"  # planifica, y luego imprime su decisión DIRECT vs ORCHESTRATE
fa dispatch         # el mismo chequeo, contra un grafo de tareas que ya escribiste
```

## Agentes soportados

| Agente | Ubicación | Fuente de identidad | Notas |
|-------|----------|-----------------|-------|
| opencode | `/usr/local/nodejs/bin/opencode` | `~/.local/share/opencode/auth.json` | También tiene modelos zen (hospedados, sin credencial) |
| kilo | `/usr/local/nodejs/bin/kilo` | no autenticado | 23 modelos gratis, sin clave necesaria |
| hermes | `hermes` en PATH | `~/.hermes/auth.json` | Multi-proveedor (nous, kilo, etc.) |
| copilot | `/usr/local/nodejs/bin/copilot` | GitHub OAuth | Medido (200 créditos, renueva mensualmente) |
| cursor | `/usr/local/nodejs/bin/cursor-agent` | estado de cursor | Medido |
| agy | `~/.local/bin/agy` | Google OAuth | Medido (límites semanales; 14+ modelos: Gemini, Claude, GPT) |
| pi | `/usr/local/nodejs/bin/pi` | `~/.pi/agent/auth.json` | Respaldado por OpenRouter |

## Características

| Característica | Qué hace |
|---------|--------------|
| **Detección de carriles** | Descubre cada credencial que tus agentes poseen, atribuye cada modelo a su billetera |
| **Envío paralelo** | Ejecuta tareas independientes en carriles separados simultáneamente |
| **Su propia rama, y luego aterriza** | En un proyecto con git cada ejecución construye en su propia rama, en su propio worktree, desde el último commit, y aterriza en la rama de la que salió solo cuando git puede hacerlo limpio; mientras corre, nunca escribe en tu directorio de trabajo |
| **Ejecución aislada** | Las tareas en paralelo corren cada una en su slot del pool, worktrees de git que se reutilizan entre tareas y ejecuciones en vez de crear/destruir uno por tarea (`--isolate`, que se activa solo para las tareas en paralelo) |
| **Cadena de alternativas** | Intenta el siguiente carril sano cuando uno falla — sin intervención manual |
| **Clasificación de agente/contenedor** | Aprende qué CLI realmente obtiene resultados por categoría, y cae al siguiente mejor contenedor sobre la misma billetera y modelo antes de intentar cualquier otra cosa (`fa profile`) |
| **Disyuntor de bucket** | Congela una billetera después de fallos consecutivos, omite todos sus modelos instantáneamente |
| **`fa dispatch`** | La decisión orquestar-vs-directo como código real, no una regla que un coordinador tiene que calcular bien a mano — imprime su evaluación, envía cuando decide hacerlo |
| **`fa rank`** | Vista de solo lectura de la cadena de candidatos clasificados para una categoría — ve por qué se eligió un modelo/agente, sin gastar una petición |
| **Rastro de exclusión** | `--dry-run` y la guarda de cadena vacía explican POR QUÉ un bucket/modelo/ruta no entró en la cadena de candidatos (enfriándose, excluido, no apto, capacidad no coincide) — no solo que ninguno lo hizo |
| **`fa quota`** | Verificación en vivo, opcional, contra el propio libro de cuentas publicado por OpenRouter (uso/límite) — el único lugar donde esta herramienta le pregunta a un proveedor directamente en vez de inferir la cuota de un intento fallido |
| **Notas de ToS por proveedor** | Nota de ToS/evidencia mantenida a mano por proveedor (`data/provider-notes.json`, opcional, mismas reglas que la semilla de modelos); `fa show`/`fa lanes -v` marca una billetera calificada con precaución o evitar |
| **Visualización de grafo** | Renderiza el grafo de tareas como diagrama ASCII (`fa graph`, `fa plan --graph`) — verifica la división antes de gastar tokens |
| **Bordes condicionales `when`** | Una tarea puede correr solo si el resultado reportado de una dependencia completada coincide — una rama real en el grafo de tareas, no solo una espera |
| **Resumen a prueba de caídas** | Registro de solo añadir; resume cualquier ejecución después de una interrupción, sin reenviar una tarea cuyo proceso hijo de una ejecución matada sigue vivo |
| **Carriles medidos** | Auto-incluye copilot/cursor/agy cuando se detectan con créditos, intentados últimos |
| **Puerta de verificación** | Verificación de sintaxis post-construcción opcional con bucle de auto-arreglo (`--validate`) |
| **Verificación del proyecto y modo push** | La verificación propia del proyecto (`verify:`) en la rama de cada ejecución antes de que aterrice, con un trabajador para un fallo; `mode: push` lleva el trabajo a una rama, un pull request y CI, y los fallos de CI de vuelta a un trabajador |
| **Handoffs** | Bloque estructurado (decisions, rejected, open) pasado a dependientes; sin llamada de modelo extra. Una dependencia que no deja handoff hace que se inyecte una advertencia suave en el prompt de su dependiente, en vez de un vacío silencioso |
| **Listas `read`** | Una tarea nombra los archivos que su trabajador abre primero, desde su propia copia del proyecto, en vez de pegarlos; una ruta que no va a estar rechaza el plan antes de que arranque un solo agente |
| **Registro de decisiones** | `.orch/decisions.md`, escrito por el coordinador, va entero en el prompt de cada trabajador: lo que vale para todas las tareas se dice una vez |
| **Preguntas** | Un trabajador que tendría que adivinar pregunta (`---QUESTION---`); la tarea espera, no se culpa al carril, el resto sigue; `fa answer` responde, `--all` al registro de decisiones |
| **`fa review`** | Qué hizo una ejecución, por tarea: cómo terminó y con qué modelo, su verificación, su commit y sus archivos, lo descartado o restaurado, y si la ejecución aterrizó |
| **Findings** | Registra lo que la herramienta notó que manejó mal; copiable a issues, o archivado directamente con `fa findings --issue --post` (pregunta una vez antes de archivar algo) |

## Capacidades

Cada agente declara lo que puede hacer. El planificador empareja los requisitos de la tarea con las capacidades del agente:

| Agente | Capacidades |
|-------|-------------|
| **opencode** | `code,reasoning,shell,git,file` |
| **kilo** | `code,reasoning,shell,git,file` |
| **hermes** | `web,browser,code,research,reasoning,shell,git,file` |
| **copilot** | `code,reasoning,shell,git,file` |
| **cursor** | `web,code,reasoning,shell,git,file` |
| **agy** | `web,code,research,reasoning,file` |
| **pi** | `code,reasoning,file` |

### Categoría → Capacidades Requeridas

| Categoría | Requerida | Agentes elegibles |
|-----------|----------|-----------------|
| **coding** | `code` | todos |
| **research** | `web` OR `research` | hermes, cursor, agy |
| **reasoning** | `reasoning` | todos |
| **fast** | `code` | todos |
| **general** | `code` | todos |

## Bootstrap (una vez por máquina)

`setup.sh` ya ejecuta esto por ti en una máquina sin registro (ver
[Configuración](#configuración-una-vez)) — esta sección es lo que ese paso
realmente hace, para ejecutarlo a mano más tarde (una credencial nueva, una
segunda máquina) o después de `setup.sh --no-bootstrap`:

```sh
fa bootstrap    # descubrir credenciales, probar billeteras, instalar habilidades
fa doctor       # verificar la máquina
fa lanes -v     # con lo que terminaste
```

`bootstrap` lee las credenciales que tus agentes ya poseen — nunca pide claves y nunca almacena una. El registro es **global a la máquina** en `~/.local/state/free-agents`. Un bootstrap sirve para cada proyecto en la caja.

`bootstrap` instala una **actualización diaria** en crontab, así que un clon fresco no necesita paso manual. `fa schedule` / `fa unschedule` lo manejan.

- **Recuerda tu `PATH`.** Cron ejecuta las tareas con un `PATH` mínimo del sistema que no encuentra ninguna de las CLIs de agente, así que `fa schedule` guarda el `PATH` de la shell desde la que lo ejecutas, y la ejecución programada (`fa refresh --scheduled`) lo restaura. ¿Instalaste un agente en otra ubicación? Ejecuta `fa schedule` de nuevo.
- **Informa sobre sí misma.** Cada ejecución queda registrada con fecha y hora en `~/.local/state/free-agents/refresh.log`, y `fa doctor` tiene una sección **daily refresh**: si la ejecución programada encuentra todos los agentes instalados, cómo terminó la última ejecución y si el registro quedó desactualizado de todos modos.
- **Corre a las 03:00, si la máquina está encendida.** Cron no recupera una ejecución perdida. Si la tuya suele estar apagada o suspendida a esa hora, elige una hora en que esté encendida: `FA_SCHEDULE_HH=13 FA_SCHEDULE_MIN=0 fa schedule` — las actualizaciones posteriores conservan esa hora.

## Añadir un nuevo agente

1. Crea `bin/lib/adapters/<agente>.sh` — implementa `agent_identify`, `agent_models`, `agent_invoke`
2. Añade al array `FA_AGENTS` en `bin/lib/adapters.sh`
3. Ejecuta `fa discover` para poblar el registro

Cada adaptador identifica credenciales, lista modelos (TSV prefijado por agente), e invoca el CLI con las banderas de contención correctas.

## Layout

```
.free-agents/
├── README.md
├── README.es.md               versión en español
├── setup.sh                   hace del directorio padre un proyecto
├── keys.env.example           plantilla para configuración de claves no interactiva (opcional)
├── AGENTS.md                  la puerta de enrutamiento que sigue el coordinador
├── prompts/coordinator.md     pega esto en cualquier TUI de agente
├── bin/
│   ├── fa                     punto de entrada único
│   ├── buckets.sh             registro de credenciales: lanes, discover, probe, show
│   ├── run.sh                 motor de envío: fallback, lease, breaker
│   ├── plan.sh                meta -> grafo de tareas
│   ├── orch.sh                grafo de tareas + resumen basado en journal
│   └── lib/                   common.sh, deps.sh, adapters.sh, classify.sh, keys.sh, install.sh, quota.sh,
│                              schedule.sh, jobs.sh, findings.sh, graph.sh, analyze.sh, herdr.sh
│       └── adapters/          un archivo por agente (opencode, kilo, hermes, copilot, cursor, agy, pi)
├── data/model-seed.json       opinión OPCIONAL de arranque en frío - edítala a mano o
│                               genérala de un leaderboard; bórrala y nada se rompe (ver su
│                               propia clave "_README" para el formato)
├── data/provider-notes.json   nota OPCIONAL de ToS/evidencia por proveedor - mismas reglas
│                               que model-seed.json arriba
├── skills/                    tarjetas de habilidades, enlazadas por `fa bootstrap`
├── state/                     el registro de credenciales (ignorado por git, regenerado)
├── docs/                      SETUP.md, historial de diseño en dev/
└── test/                      CLIs de agente stub + harness, para pruebas offline
```

## Estado

```
~/.local/state/free-agents/buckets.json   billeteras + salud   GLOBAL (aprendido)
<proyecto>/.orch/tasks.json               grafo de tareas    POR PROYECTO (confirmado)
<proyecto>/.orch/config.yaml              modo de proyecto   POR PROYECTO (confirmado)
<proyecto>/.orch/decisions.md             registro de decisiones POR PROYECTO (confirmado)
<proyecto>/.orch/journal.ndjson           registro de solo añadir POR PROYECTO
<proyecto>/.orch/results/                 transcripciones de agente POR PROYECTO
<proyecto>/.orch/handoffs/                handoffs de tareas POR PROYECTO
<proyecto>/.orch/worktrees/               worktrees          POR PROYECTO (temp: run/ de la ejecución, slots del pool, solo-N de fa run)
<proyecto>/.orch/history/                 journals de planes anteriores POR PROYECTO (ignorado por git)
<proyecto>/.orch/jobs/                    trabajos en segundo plano POR PROYECTO (ignorado por git)
<proyecto>/.orch/learnings.md             patrones de ejecuciones POR PROYECTO (fa analyze --learnings)
```

Un plan nuevo empieza un journal nuevo: `fa orch run` (o `fa dispatch`) con un plan distinto al del journal lo mueve a `.orch/history/`, así una tarea de un plan nuevo nunca cuenta como hecha porque un plan anterior tenía una tarea con el mismo id. `fa resume`, y volver a correr el mismo plan, lo conservan — las tareas hechas siguen hechas.

## Reproducibilidad

**Reproducible:** la herramienta, la instalación, las reglas de enrutamiento, la taxonomía de errores, y la *forma* de una ejecución.

**No reproducible, por naturaleza:**
- **Salida del modelo.** Modelos gratuitos son no determinísticos; el mismo plan produce código diferente cada ejecución. Las tareas declaran `files` y el corredor las verifica.
- **Qué modelo sirve una tarea.** Depende de la salud de la billetera en vivo. El journal registra qué pasó realmente.
- **El roster de modelos gratuitos.** Proveedores agregan y remueven modelos gratis constantemente. Re-ejecuta `fa discover && fa probe` para auto-sanar.

Un **proyecto** es reproducible: confirma `.orch/tasks.json`, y cualquiera con sus propios carriles puede ejecutar `fa orch run .orch/tasks.json`.

## Pruebas

```sh
bash test/run_all.sh               # todas las suites, offline: CLIs de agente stub, registro fixture
bash test/e2e/real_clis.sh         # los opencode, kilo y pi de verdad, contra un modelo guionado en loopback
bin/lib/classify.sh --self-test    # taxonomía de errores, 61 casos, offline, ~1s
bin/fa doctor                      # deps, CLIs de agente+versiones, presencia, self-test, lanes
bin/fa lanes                       # verificación de humo: >0 significa que las credenciales funcionan
DRY_RUN_LIMIT=0 bin/run.sh --dry-run   # la cadena candidata completa, gasta nada
```

CI ejecuta la misma suite en cada push a master y en cada pull request, en Ubuntu 24.04 y 26.04 (`.github/workflows/tests.yml`). Cuando cambia `bin/`, también ejecuta los CLIs de verdad, cada uno en la versión con la que se verificó su adaptador (`.github/workflows/real-clis.yml`; `test/README.md` dice qué revisa esa suite).

## Documentación

- **`docs/WALKTHROUGH.md`** — una semana con fa contada como historia (en inglés): un proyecto pequeño desde `mkdir` hasta producción, desde la silla del director (empieza aquí)
- **`docs/SETUP.md`** — instalación, dónde cada agente esconde sus credenciales, layout completo de archivos
- **`docs/dev/PARADIGMS.md`** — paradigmas de flujo de trabajo multi-agente: framework Grafo/Bucle/Contenedor, cobertura de fa, brechas y roadmap priorizado
- **`docs/dev/ALIGNMENT.md`** — el diseño y cada hallazgo
- **`docs/dev/SESSION.md`** — estado actual, invariantes, bugs

## Peligros

- **Haz commit de lo que un trabajador tiene que ver.** Una ejecución trabaja en una copia hecha desde tu último commit, así que un archivo que solo está en tu directorio de trabajo - nuevo, o cambiado y sin commit - no existe para sus trabajadores. Una ruta de `read` sin commit rechaza el plan; cualquier otra cosa simplemente falta.
- **Quédate en la rama de la que salió una ejecución.** Aterriza ahí al terminar; si cambiaste de rama, o tienes un cambio sin commit en un archivo que la ejecución cambió, no aterriza: el trabajo espera en su rama, y `fa status` dice por qué y da el `git merge`.
- **Declara cada archivo que una tarea escribe.** Con la lista de solo lectura, un archivo nuevo que un trabajador crea en una ruta protegida (una prueba que no le pidieron) se elimina, y en un worktree cualquier cambio fuera de los archivos declarados se descarta al fusionar - se reporta en `fa status` y se guarda como parche, pero no se aplica. Un proyecto creado antes de los archivos de solo lectura no tiene línea `readonly:` en `.orch/config.yaml`: agrégala (mira la configuración de un proyecto nuevo para el valor por defecto).
- Estos CLIs **salen 0 en fallos duros** (hermes devuelve 0 en HTTP 404 y en un rechazo de facturación). Clasifica por salida, nunca por código de salida.
- **La contención difiere por agente**: `opencode --dir`, `kilo --dir`, y hermes vía `HOME`.
- Una ruta es `(agente, modelo, **proveedor**)`. `hermes -m X` se resuelve contra su proveedor *activo* solamente.
- Un modelo aún puede escribir a una ruta absoluta sin importar cualquier bandera. **Verifica los archivos.**
- **El campo `free` en la salida del adaptador debe ser literal `true` o `false`** — el analizador en `buckets.sh` verifica `(.[4]==\"true\")`, no una etiqueta libre como `"free"`.
- **Mantén el formato TSV estricto**: 7 campos separados por tabulaciones para modelos (`agente proveedor model_arg upstream free context max_output`), 6 para identidades (`agente proveedor billetera ident source extra`). Cualquier nueva línea literal en el campo `extra` rompe el constructor de registros.
- **Un `when.dep` también debe estar listado en el propio `deps` de esa tarea.** `when` solo decide si correr una vez que su dependencia ya terminó; sin la entrada `deps` correspondiente, la tarea podría volverse elegible antes de que esa dependencia llegue a correr. `fa plan`/`check_graph_integrity` rechazan un plan que se equivoca en esto, pero un `tasks.json` editado a mano no se detecta hasta el envío.
- **`fa dispatch`/`fa go` sin meta lee el `tasks.json` que ya está en disco** — nunca vuelve a planificar si ya existe uno. Pasa una meta explícitamente (`fa dispatch "meta"`) cuando quieras un plan nuevo en vez de evaluar lo que ya está ahí.
