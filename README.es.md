<div align="center">

<img src="docs/screenshots/icon.png" width="112" height="112" alt="">

# UsageSwitch

**Vea cuánto uso de IA le queda. Cambie de cuenta cuando usted decida.**

Una app nativa de macOS para la barra de menús, pensada para quienes trabajan con Claude, Codex, Grok Build (Cursor) y otras herramientas de IA — a menudo con más de una cuenta cada una.

[![Última versión](https://img.shields.io/github/v/release/deximple/usageswitch?style=flat-square&label=release&color=111)](https://github.com/deximple/usageswitch/releases/latest)
![macOS 15+](https://img.shields.io/badge/macOS-15%2B-111?style=flat-square&logo=apple&logoColor=white)
![Apple silicon and Intel](https://img.shields.io/badge/Apple%20silicon%20%2B%20Intel-universal-111?style=flat-square)
[![CI](https://img.shields.io/github/actions/workflow/status/deximple/usageswitch/ci.yml?branch=main&style=flat-square&label=CI)](https://github.com/deximple/usageswitch/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-111?style=flat-square)](LICENSE)

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-Hans.md) · **Español**

<a href="https://github.com/deximple/usageswitch/releases/latest"><img src="https://img.shields.io/badge/Descargar-UsageSwitch%20para%20macOS-0A84FF?style=for-the-badge&logo=apple&logoColor=white" alt="Descargar UsageSwitch para macOS"></a>

<br><br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/es/menu-dark.png">
  <img src="docs/screenshots/es/menu-light.png" width="360" alt="El menú de UsageSwitch: límites restantes de las cuentas de Claude, Codex y Grok Build (Cursor), cada una con una barra, el porcentaje restante y el tiempo hasta el reinicio">
</picture>

<sub>Todas las capturas y animaciones de este documento usan los datos de demostración integrados en la app. Ninguna cuenta real.</sub>

</div>

---

**Contenido** —
[Qué hace](#qué-hace) ·
[Verlo en acción](#verlo-en-acción) ·
[Instalación](#instalación) ·
[Primeros pasos](#primeros-pasos) ·
[Cómo leer la lista](#cómo-leer-la-lista-de-uso) ·
[Mensajes de estado](#cuando-una-fila-muestra-un-mensaje) ·
[Herramientas compatibles](#herramientas-compatibles) ·
[Guía](#guía) ·
[Cambiar de cuenta](#cambiar-de-cuenta) ·
[Pestaña API](#pestaña-api) ·
[Ajustes](#ajustes) ·
[Privacidad](#privacidad-y-seguridad) ·
[Línea de comandos](#línea-de-comandos) ·
[Preguntas frecuentes](#preguntas-frecuentes) ·
[Limitaciones](#limitaciones) ·
[Desinstalación](#desinstalación) ·
[Compilar](#compilar-desde-el-código-fuente)

## Qué hace

| | |
|---|---|
| 📊 **Todos los límites de un vistazo** | Límites de sesión, diarios, semanales y mensuales de cada cuenta, mostrados como la parte que **queda** y el tiempo hasta el reinicio. |
| 🧭 **Solo lo que de verdad usa** | La lista muestra las herramientas instaladas en este Mac y las cuentas que registró. Una herramienta que no tiene nunca aparece, y nada se lee de ella; una que apague u oculte sale de la lista. Para Claude y Codex, los registros de uso locales detrás de la Guía y la pestaña API siempre se leen — eso no se puede desactivar. |
| 💡 **Una sugerencia, nunca un piloto automático** | La **Guía** — impulsada por esas lecturas locales siempre activas — sugiere qué cuenta — y qué modelo y esfuerzo — encaja con lo que queda, muestra por qué y avisa cuando un límite va camino de agotarse antes de reiniciarse. Nunca cambia, abre ni inicia sesión por sí misma. |
| 🔁 **Cambio con un clic** | Cambie el inicio de sesión de Claude Desktop entre cuentas guardadas (con verificación y reversión automática), y use cuentas de Codex en paralelo en ventanas independientes. |
| 🔒 **Privada por diseño** | Sin analítica ni telemetría. Las actualizaciones solo se buscan cuando usted lo pide, o a diario si lo permite. Los correos se muestran ocultos. Las siete herramientas opcionales están apagadas hasta que las encienda una a una. |

## Verlo en acción

<p align="center">
  <img src="docs/screenshots/es/demo.gif" width="640" alt="Animación: la lista de uso, la Guía sugiriendo una cuenta, y Claude Desktop cambiando a esa cuenta">
</p>

1. **Vea** — haga clic en el icono de la barra de menús. Cada cuenta muestra cuánto queda de cada límite y cuándo se reinicia.
2. **Obtenga una sugerencia** — abra la **Guía** para ver qué cuenta aún tiene margen para el tipo de trabajo que va a hacer.
3. **Cambie** — en la pestaña **Claude**, haga clic en **Cambiar**. UsageSwitch reinicia Claude Desktop con esa cuenta, lo confirma y revierte si algo falla.

Usted decide cada paso. Que un límite se agote nunca desencadena un cambio, una apertura ni un inicio de sesión.

## Instalación

**Requisitos:** macOS 15 Sequoia o posterior, en Apple silicon o Intel.

1. Descargue `UsageSwitch-<version>.dmg` de la [última versión](https://github.com/deximple/usageswitch/releases/latest).
2. Ábralo y arrastre **UsageSwitch** a **Aplicaciones**.
3. Abra UsageSwitch. Vive en la barra de menús y no tiene icono en el Dock. Al abrirlo desde Finder también aparece su ventana.

Las versiones están firmadas con un Developer ID y notarizadas por Apple, así que macOS solo muestra el aviso habitual de "descargado de Internet" la primera vez.
Cada versión incluye `SHA256SUMS.txt` por si quiere verificar la descarga.
Para actualizar, use **⚙︎ › Buscar actualizaciones…**. En las versiones con el canal de actualizaciones activado busca ahí mismo — instalar siempre le pregunta antes — y el aviso único de Sparkle decide si además puede comprobar a diario en segundo plano. Si no, abre la página de versiones.

## Primeros pasos

### 1. Mire la pestaña Uso

La pestaña **Uso** es lo primero que verá. Las lecturas de Claude Code y Codex empiezan solas porque provienen de los programas de línea de comandos de esas herramientas.
Si una lista está vacía, esa herramienta aún no ha iniciado sesión — vea [Mensajes de estado](#cuando-una-fila-muestra-un-mensaje).

### 2. Active las herramientas que usa (opcional)

Grok Build (Cursor), Grok, Gemini, Antigravity, Devin, OpenCode Go y GitHub Copilot están **apagados por defecto**. Para cada uno que use:

- haga clic en **Conectar uso** en su fila, o abra **⚙︎ › Conexiones de uso**;
- lea el diálogo — indica exactamente qué se lee y a dónde van las peticiones;
- haga clic en **Activar**.

Apagar una conexión en **⚙︎ › Conexiones de uso** deja de leerla y quita su fila de la lista; vuelva a encenderla allí para recuperarla. Una herramienta que no use también puede ocultarse con **Ocultar** en su fila.

### 3. Dé a las cuentas de Claude guardadas sus propios números (opcional)

Los inicios de sesión de Claude Desktop no informan de cuota, así que una cuenta de Claude guardada muestra **No vinculada a la cuota CLI** hasta que la vincule a un perfil de Claude Code con sesión en la misma cuenta:

```bash
# Cree un perfil de Claude Code independiente para su cuenta "Work" e inicie sesión
CLAUDE_CONFIG_DIR="$HOME/.claude-work" claude
```

Luego, en UsageSwitch, abra los **Detalles** de esa cuenta → **Conectar uso mediante un perfil CLI…** → elija la carpeta (pulse <kbd>⌘</kbd><kbd>⇧</kbd><kbd>.</kbd> para ver carpetas ocultas) → **Activar**.
UsageSwitch solo muestra los números cuando antes y después de cada lectura el perfil coincide con la cuenta guardada en los IDs de cuenta/org y en la org, la carpeta de configuración y el correo que reporta la CLI.

### 4. Guarde cuentas para cambiar entre ellas

- Pestaña **Claude**: con Claude Desktop con sesión iniciada, haga clic en **Guardar sesión actual**. Haga clic en **Iniciar sesión con otra cuenta**, inicie sesión y guarde de nuevo. Repita para cada cuenta.
- Pestaña **Codex**: haga clic en **Añadir cuenta de Codex** e inicie sesión en su navegador. Las carpetas de Codex encontradas en este Mac aparecen en **Encontradas en este Mac**; haga clic en **Añadir a la lista** en las que quiera.

## Cómo leer la lista de uso

La primera vez que abre el menú, una guía breve señala una lista de ejemplo y dice qué significa cada parte. Puede omitirla. **⚙︎ › Cómo leer la lista**, en el menú, muestra lo mismo en una sola página cuando quiera.

Cada límite es una fila. Cuando una herramienta tiene más de una cuenta, cada cuenta es una línea encima de sus filas.

| Lo que ve | Qué significa |
|---|---|
| `Semanal ▬▬▬▭▭ 45%  3d 23h` | Un límite: su nombre, una barra, la parte que **queda** y el tiempo hasta el reinicio. En el menú, los dos números van bajo **Restante** y **Reinicio**, escritos una vez arriba. |
| Una hora de reinicio tenue, normal o en negrita | En el menú, cuanto más cerca está el reinicio, más clara se ve su hora. La de un límite agotado no se atenúa por lejos que esté, salvo que un límite más largo también esté agotado. |
| **Personal** | El nombre visible de la cuenta. Cámbielo en **Detalles** → **Editar nombre**. |
| Un punto azul antes del nombre | La sesión en uso ahora mismo: la sesión CLI actual o la app que está abierta. La ventana principal lo dice con palabras, como **En uso**, **En uso · CLI**, **En uso · App** o, en Codex, **Abierta**. |
| Una palabra al final de la línea de una cuenta | Solo aparece cuando hay algo que hacer o que saber. **Sesión requerida**. **Sin conectar**: una cuenta de Claude guardada sin perfil CLI vinculado. **Pago por API**: un perfil de clave de API; se factura por uso y no tiene límite de suscripción, así que nunca cuenta como cuota restante. |
| `↘ Semanal se agota en ~2d 4h` | Este límite va camino de vaciarse antes de reiniciarse: al ritmo de las últimas lecturas, o a su ritmo medio hasta ahora. Cuando el ritmo se midió con lecturas recientes, la ventana principal y **Detalles** lo dicen además con una frase: *podría agotarse en 5h*. |
| `Cursor Models`, `Gemini Models`… | Un límite que aplica solo a algunos modelos, con el nombre que le da el proveedor. En el menú, un grupo de modelos con más de un límite (Antigravity) lleva una línea de título, y las filas debajo solo muestran *Semanal*, *Sesión*… |
| **2 cuentas sin conectar ›** | Cuentas de Claude guardadas sin nada que mostrar ni que hacer — sin perfil CLI vinculado, sin estar en uso y con la sesión en orden — en una sola línea. Abre la pestaña Claude. |
| **Más límites (2) ›** | El menú muestra tres límites por cuenta, más los que estén fijados o vayan camino de agotarse. El resto está en **Detalles**. |
| Una chincheta junto al nombre de un límite | Un límite que fijó para la barra de menús (vea *Elegir el límite de la barra de menús* más abajo). |
| Un reloj y `—` | No hay un valor actual: la lectura falló o es antigua. No se inventa ningún número y, cuando la lectura falló, una línea bajo la cuenta dice por qué. Un número sigue siendo actual durante diez minutos aunque una lectura posterior no obtenga respuesta; **Detalles** dice cuándo fue el último intento. |

Al hacer clic en la línea de una cuenta en el menú se abre **Detalles**: una ventana con todos los límites, horas de reinicio, el origen de la lectura y la versión de la herramienta. La ventana principal muestra además lo que la lista del menú omite: el correo oculto (`al•••kim@example.com`; active **⚙︎ › Mostrar siempre los correos** para verlo completo) y el plan que informa el proveedor (`Pro Lite`, `Plus`, `Team`…), que también están en las pestañas Claude y Codex, y los reinicios de límite gratuitos que OpenAI dio a una cuenta de Codex (*Reinicios de límite: 2 · el primero vence en 18d 5h*; UsageSwitch solo los lee, use un reinicio en el propio Codex).

**Colores de la barra:** el color es cuánto queda. Verde: hay margen. Ámbar con un triángulo de aviso: ha llegado a su nivel de aviso (80 % usado por defecto). Rojo con un signo de exclamación: casi agotado, queda un 10 % o menos (un 5 % con el nivel de aviso del 90 %). Una barra vacía con una señal de prohibido: agotado. Cuando una lectura no es actual, el menú muestra una barra vacía con un reloj, y la ventana principal muestra el valor antiguo como una barra gris atenuada con cuánto hace que se leyó (*actualizado hace 12m*); para una sesión que no se puede leer ahora, es su última lectura correcta, y solo se muestra si UsageSwitch puede saber que la sesión no ha cambiado. Una ventana cuyo reinicio ya pasó no muestra número.

**Pie:** *actualizado hace 1m*, y en la ventana principal también *Próxima actualización en 4m*. UsageSwitch se actualiza cada 5 minutos, justo después de que un límite se reinicie y al pulsar ↻. Si una lectura no obtiene respuesta mientras su número sigue siendo actual, lo intenta de nuevo a los 3 minutos. Cuando el Mac sale del reposo, una lectura que falló se vuelve a intentar 30 segundos, 1 minuto y 2 minutos después — como máximo tres veces por cada reactivación.

**Elegir el límite de la barra de menús:** elija un límite en **⚙︎ › Uso en la barra de menús**, o haga clic con el botón derecho en un límite y elija **Fijar**. La barra de menús muestra entonces ese límite (por ejemplo *Semanal 25% restante*) en lugar del más ajustado. Lo elegido en **Uso en la barra de menús** tiene prioridad sobre lo fijado; **Automático (el límite con menos restante)** vuelve a lo fijado y, si no hay, al más ajustado.

<p align="center">
  <img src="docs/screenshots/es/all-usage.png" width="640" alt="La ventana principal listando cada herramienta detectada: Claude, Codex, Grok Build (Cursor), Grok, Gemini, Devin y OpenCode con sus límites">
</p>

## Cuando una fila muestra un mensaje

Una fila sin números siempre dice por qué. Esto es lo que significa cada mensaje y qué hacer.

| Mensaje | Por qué | Qué hacer |
|---|---|---|
| **Conexión de uso necesaria** | Esta herramienta opcional aún no se ha encendido. | Haga clic en **Conectar uso**, o use **⚙︎ › Conexiones de uso**. ¿No la usa? Haga clic en **Ocultar**. |
| **No se encontró sesión: inicia sesión en *X* primero** | La herramienta está instalada pero sin sesión en este Mac. | Inicie sesión en esa herramienta una vez. |
| **El perfil de CLI de esta cuenta no tiene la sesión iniciada — consulta Detalles** | El perfil de CLI enlazado a una cuenta de Claude guardada está desconectado, por lo que su última lectura queda atenuada. | En **Detalles**, pulse **Iniciar sesión en Terminal** — o copie el comando y ejecútelo usted mismo — e inicie sesión con la misma cuenta. |
| **Sesión caducada: ejecuta *`command`* una vez en Terminal** | Su inicio de sesión guardado ha caducado. | En los **Detalles** de la fila, pulse **Iniciar sesión en Terminal** (Codex se inicia desde la pestaña Codex): Terminal se abre y ejecuta el comando de inicio de sesión de la propia herramienta, y UsageSwitch no lee nada de lo que imprime. O ejecútelo usted mismo: `claude auth login`, `codex login`, `cursor-agent login`, `grok login`, `gemini`, `agy`, `devin auth login`, `opencode auth login` o `gh auth login`. |
| **Sesión rechazada: ejecuta *`command`* una vez en Terminal** | El proveedor rechazó el inicio de sesión guardado — fue revocado, reemplazado por el de otra app, o pertenece a una cuenta que esta herramienta no sirve. | Pulse **Iniciar sesión en Terminal** en **Detalles**, o ejecute el comando mostrado, e inicie sesión con la cuenta que quiere ver. |
| **No vinculada a la cuota CLI** | Una cuenta de Claude Desktop guardada no tiene perfil de Claude Code vinculado. | [Vincule un perfil](#3-dé-a-las-cuentas-de-claude-guardadas-sus-propios-números-opcional) en **Detalles**. |
| **No informa uso** | La herramienta respondió sin número de uso: un perfil de clave API (sin límite de suscripción), una carpeta Codex sin sesión, o una cuenta sin límite de suscripción. | Nada que arreglar. Use la [pestaña API](#pestaña-api) para estimaciones de gasto (solo cuentas Codex con clave API). |
| **Esta cuenta no es apta para el uso de *X*** | El proveedor dice que el plan de esta cuenta no tiene cuota que mostrar. | Nada que arreglar. |
| **Google ya no ofrece cuota de Gemini CLI para cuentas individuales (ahora en Antigravity)** | Google movió las cuentas individuales a Antigravity. | Active **Antigravity**; su límite *Gemini Models* muestra la misma cuota. |
| **La lectura del uso fue rechazada** | El programa de línea de comandos de la herramienta se detuvo sin devolver un informe de uso. | Reintenta en la próxima actualización. Si sigue ocurriendo, abra la herramienta una vez en Terminal para comprobar que tiene sesión iniciada y funciona. |
| **El uso llegó de otra cuenta, así que no se muestra** | El inicio de sesión cambió durante una lectura. UsageSwitch nunca muestra números de otra cuenta. | Espere a la próxima actualización. |
| **No se pudo leer el uso — esta versión de *X* puede necesitar una actualización de UsageSwitch** | El formato de respuesta de la herramienta cambió. | Busque un UsageSwitch más nuevo, o [abra un issue](https://github.com/deximple/usageswitch/issues). |
| **Tiempo de espera agotado al leer el uso** · **No se pudo contactar con el servicio** · **El servicio tiene problemas — inténtalo más tarde** · **Demasiadas solicitudes — inténtalo más tarde** | Un problema temporal de red o de servicio. | Reintenta en la próxima actualización. |
| **No se pudo leer la sesión guardada de *X*** | Se denegó o no se respondió al aviso del llavero, el llavero está bloqueado o no se pudo leer el archivo de inicio de sesión de la propia herramienta. | Si macOS pregunta por el llavero, introduzca su contraseña y elija **Permitir siempre** si aparece. En cualquier caso, reintenta en la próxima actualización. |
| **No se encontró la herramienta de línea de comandos** | El programa de línea de comandos de la herramienta no está instalado o no está en su `PATH`. | Instálelo, o revise su `PATH`. |
| **Ajustes gestionados — no se puede leer el uso** | Su organización gestiona los ajustes de Claude Code en este Mac. | Es de esperar. UsageSwitch no lee el uso ahí. |
| **Reinicio pasado — se necesita actualizar** | El límite se ha reiniciado desde la última lectura. | Pulse ↻ o espere un momento. |

## Herramientas compatibles

| Herramienta | Lo que ve | De dónde vienen los números | Cómo activarla |
|---|---|---|---|
| **Claude Code** | Límites de sesión (5 h), semanales y semanales por modelo | El `/usage` del CLI `claude`. Con cuentas de Claude guardadas, también `claude auth status`: si nombra una de ellas, el CLI por defecto se muestra en la fila de esa cuenta, no en una fila propia | Automático |
| **Cuentas de Claude Desktop guardadas** | Igual que Claude Code | Un perfil de Claude Code que usted vincula (`claude auth status`, luego `/usage`) | Por cuenta, en **Detalles** |
| **Codex** | Límites de sesión y semanales, por cuenta de ChatGPT, y los reinicios de límite que tenga la cuenta | `codex app-server` | Automático |
| **Grok Build (Cursor)** | Total Mensual, más *Cursor Models* y *Other Models* | La API de uso de Cursor, con el inicio de sesión de `cursor-agent` | ⚙︎ › Conexiones de uso |
| **Grok** | Límite semanal | El endpoint de uso del CLI de Grok | ⚙︎ › Conexiones de uso |
| **Gemini** | Límites de entrada y salida por modelo | La cuota de Gemini Code Assist, con el inicio de sesión del CLI de Gemini | ⚙︎ › Conexiones de uso |
| **Antigravity** | Límites por grupo de modelos (por ejemplo *Gemini Models*) | La pantalla `/usage` de `agy`, más una API de cuota de solo lectura en cada actualización (también es el respaldo cuando no se puede leer la pantalla) | ⚙︎ › Conexiones de uso |
| **Devin** | La cuota que informa el CLI de Devin | El estado de usuario del CLI de Devin | ⚙︎ › Conexiones de uso |
| **OpenCode Go** | Límites rodantes de 5 horas, semanales y mensuales | El endpoint de uso de OpenCode Go | ⚙︎ › Conexiones de uso |
| **GitHub Copilot** | Cuotas de chat, completados e interacciones premium, más la fecha de reinicio y el plan | El endpoint de cuota de Copilot de GitHub, con el inicio de sesión del CLI `gh` | ⚙︎ › Conexiones de uso |

Una herramienta aparece cuando su programa de línea de comandos está en su `PATH` (o en `~/.local/bin`, las carpetas habituales de npm, bun y Volta, `/opt/homebrew/bin` o `/usr/local/bin`), o su app está en `/Applications` o `~/Applications`. Encontrar una herramienta nunca la ejecuta.

<details>
<summary><b>Exactamente qué lee y envía cada conexión opcional</b></summary>

<br>

Cada conexión opcional lee el inicio de sesión local propio de la herramienta, lo conserva solo en memoria y envía peticiones HTTPS de solo lectura a una lista fija — un host por herramienta, dos para Gemini y Antigravity (su endpoint de cuota más `oauth2.googleapis.com` para renovar el token). Las redirecciones se rechazan y las respuestas se limitan a 1 MiB. Nada se registra ni se guarda.

| Herramienta | Inicio de sesión local que lee | Host que contacta | Notas |
|---|---|---|---|
| Grok Build (Cursor) | La entrada de Cursor en el llavero o, si no existe, `~/.cursor/auth.json` | `api2.cursor.sh` | Una petición por actualización. Si el token guardado ha caducado, UsageSwitch ejecuta primero `cursor-agent status` una vez para que cursor-agent renueve su propio inicio de sesión; un token que sigue caducado no envía petición. Un `cursor-agent login` de navegador dura unos 60 días; un inicio de sesión con clave de API, una hora. Grok Bot y el gasto bajo demanda no se leen. |
| Grok | El archivo de inicio de sesión del CLI de Grok (`~/.grok/auth.json`); ejecuta `grok usage --json` para sesiones Cursor de Grok 2.x | `cli-chat-proxy.grok.com` (solo 1.x; 2.x gestionado por `grok`) | Experimental. Nunca envía tokens de Cursor a xAI y borra `XAI_API_KEY`. |
| Gemini | El ítem del llavero del CLI de Gemini o, si no existe, `~/.gemini/oauth_creds.json` | `cloudcode-pa.googleapis.com`, `oauth2.googleapis.com` | Si el token de acceso caducó, UsageSwitch usa el token de actualización guardado con el propio cliente de inicio de sesión del CLI de Gemini instalado para obtener un token temporal solo en memoria. Nunca escribe nada. Hasta tres peticiones por actualización. |
| Antigravity | CLI oficial `agy usage --json` con el inicio de sesión propio de agy (en versiones anteriores sin `usage --json`, recurre a `/usage` en un terminal oculto desde su carpeta personal) | Ninguno (gestionado por `agy`) | UsageSwitch nunca lee elementos del llavero ni archivos de token de agy ni llama directamente a las API de Google. En versiones anteriores de `agy`, arranca con sus ajustes normales, incluidos los servidores MCP que configure, y UsageSwitch nunca responde a los avisos de agy. |
| Devin | Las credenciales y la versión del CLI de Devin | `server.codeium.com` | Requiere una versión compatible del CLI de Devin. |
| OpenCode Go | La base de datos `opencode.db` de OpenCode 2 (tabla `credential`, solo lectura), con respaldo en `auth.json` de OpenCode 1 | `opencode.ai` | Solo el plan Go, no otro uso de OpenCode. Lee el inicio de sesión activo de la consola opencode.ai (con su espacio de trabajo) o la clave guardada sin escribir ni actualizar tokens. |
| GitHub Copilot | `gh auth token` en el binario `gh` detectado — el inicio de sesión propio del CLI de GitHub | `api.github.com` | Una petición de solo lectura por actualización al endpoint no oficial `/copilot_internal/user`; el token se queda en memoria y `gh` nunca hace la llamada a la API. El endpoint no está documentado y puede cambiar sin aviso. |

Son endpoints privados, no APIs públicas estables. Una actualización del proveedor puede romper una lectura hasta que se actualice UsageSwitch — la fila entonces lo dice en lugar de mostrar números incorrectos.
La lista completa de archivos leídos y escritos está en [PRIVACY.md](PRIVACY.md) (en inglés).

</details>

## Guía

Haga clic en **Guía** encima de la lista para abrirla. Un pequeño punto junto a ella significa que hay una sugerencia lista (apague el punto con **⚙︎ › Mostrar el indicador de Guía**).

- **Modo** — limita qué modelo y qué esfuerzo puede elegir una sugerencia:

  | Modo | Sugiere como máximo |
  |---|---|
  | *Ahorro* | modelos de gama media, esfuerzo medio |
  | *Equilibrado* | modelos de frontera a esfuerzo medio, o de gama media a esfuerzo alto |
  | *Enfoque* | modelos de frontera, esfuerzo alto |
  | *Urgente* | modelos de frontera, esfuerzo Máximo — pregunta antes, y vuelve a *Equilibrado* en el próximo reinicio de 5 horas de Claude (o tras cinco horas) |

- **Tarea** — deslice de *Programación sencilla* a *Máximo razonamiento* para decir qué va a hacer.
- **Sugerencia** — una línea que nombra el proveedor y la cuenta, el modelo y el esfuerzo que encajan con lo que queda ahora (*Sugerido: …*; con una sola cuenta que comparar, *Disponible: …*). Cuando nada encaja con el modo y la tarea, la Guía dice *Nada encaja con este modo y tarea ahora mismo.* — pruebe otro modo u otra tarea. (Solo si no puede cargar su catálogo de modelos integrado compara en su lugar las cuentas de suscripción de Codex por el margen que les queda.) Los perfiles de clave de API nunca se sugieren.
- **Por qué esta sugerencia** — al desplegarla muestra hasta cuatro cuentas con las que se comparó (el límite que frena, la parte restante y cuándo se reinicia) y las cuentas **Excluidas**: en el nivel de aviso, que podrían agotarse antes del reinicio o que esperan una lectura nueva.
- **Lo que viene** — a partir del ritmo de cada límite (el reciente cuando dos lecturas coinciden; si no, su media hasta ahora), la Guía lista hasta tres cuentas que podrían agotarse antes de reiniciarse, la más próxima primero. No se proyecta nada antes de que pase el 15% de la ventana de un límite. Un límite a punto de reiniciarse cuenta la parte que se perdería sin usar, así que un 60% restante tres horas antes del reinicio semanal queda por delante de un 70% restante con seis días por delante. Para la cuenta sugerida añade *Repartido por igual, alrededor de 15% al día alcanza hasta el reinicio*.
- **Una opción más ligera** — cuando una cuenta va camino de agotarse y sus registros muestran qué usó sobre todo el último día, la Guía nombra un modelo o esfuerzo más ligero del mismo fabricante (*opción más ligera: …*). Indica una dirección, no un ahorro.
- **Cuando nada tiene margen** — la Guía dice *Ninguna cuenta tiene margen ahora mismo.* y qué límite se libera primero. Las herramientas que no puede clasificar (Grok Build (Cursor), Devin, Copilot, Antigravity) y aún tienen margen aparecen como *Sin clasificar, pero con margen*, dos como máximo.
- **Reinicios de límite** — señala una cuenta de Codex agotada que tiene un reinicio de límite (*puedes usar uno tú mismo*), y también un reinicio que vence en menos de dos días.

Las previsiones son estimaciones a partir de las lecturas que ya se muestran. La Guía solo sugiere: nunca cambia de cuenta, inicia sesión ni usa un reinicio de límite. Para actuar, cambia usted mismo.

<details>
<summary><b>Qué lee y guarda la Guía</b></summary>

<br>

- **Lee:** sus lecturas de uso, más los campos de modelo, esfuerzo, marca de tiempo y recuento de tokens de los registros de sesión locales de Claude Code y Codex. El contenido de las conversaciones nunca se lee.
- **Datos de modelos:** un catálogo fijo de modelos que viene dentro de la app. Nada se descarga en ejecución.
- **Guarda:** pequeños archivos locales de aprendizaje indexados por hashes de cuenta con sal — sin nombres, correos ni contenido. Los archivos en crudo se archivan a los 14 días y se eliminan a los 180.
- **Borrar:** **⚙︎ › Borrar datos de aprendizaje** los elimina ahora. Sus ajustes de modo y tarea se conservan.

</details>

## Cambiar de cuenta

### Claude Desktop (pestaña Claude)

Guarde el inicio de sesión de Claude Desktop de cada cuenta una vez y luego haga clic en **Cambiar** en cualquiera de ellas. Un cambio:

1. pregunta primero si hay sesiones de Claude Code en marcha (su historial se conserva);
2. pausa todo lo que relanzaría Claude durante el cambio, y luego cierra Claude con normalidad. Nunca fuerza la salida de Claude por su cuenta: si Claude sigue sin cerrarse tras 10 segundos, aparece el botón **Forzar salida de Claude…**, y esa decisión es suya — lo que no esté guardado en Claude se pierde y las sesiones de Code en curso terminan;
3. intercambia el inicio de sesión local, arranca Claude y confirma la cuenta desde su registro;
4. revierte a la cuenta anterior si algún paso falla.

Mientras dura un cambio, la ventana muestra en una línea el paso en curso; **Pasos** abre la lista completa.

Su primer cambio crea una copia de seguridad única del inicio de sesión original. Nada se cierra sesión en el servidor.
**Iniciar sesión con otra cuenta** borra el inicio de sesión solo en este Mac, y solo después de guardar el actual.

### Codex (pestaña Codex)

En **Cuentas de Codex**, cada cuenta tiene su propia carpeta de Codex y se abre en su propia ventana, así que varias cuentas pueden funcionar en paralelo.
El inicio de sesión siempre pasa por el propio `codex login` de Codex en su navegador, y los archivos de sesión nunca se copian entre carpetas.
**Eliminar** cierra la sesión de esa cuenta en este Mac y mueve su carpeta a la Papelera. **Quitar de la lista** solo oculta una carpeta encontrada en este Mac. El `~/.codex` estándar no se puede eliminar.

<p align="center">
  <img src="docs/screenshots/es/codex.png" width="640" alt="La pestaña Codex: varias cuentas de Codex, cada una con su carpeta, plan y botón Abrir o Mostrar">
</p>

## Pestaña API

Para cuentas que usan una clave de API en lugar de una suscripción:

- **Presupuestos** — establezca un saldo prepagado o una cuota mensual (con su día de reinicio) para Anthropic, OpenAI, Google o xAI.
- **Estimaciones** — gasto de los últimos 7 días, la tasa diaria media y aproximadamente cuántos días dura su presupuesto. Se estiman solo a partir de los registros CLI locales de cuentas con clave de API, nunca del proveedor.
- **Gasto real** — registre una **clave admin de facturación** (Anthropic `sk-ant-admin-*`, o una clave admin de OpenAI / una clave con el permiso `api.usage.read`) y el endpoint de costos de la organización del propio proveedor sustituye las estimaciones por cifras reales: el gasto de este mes y el de los últimos 7 días, con la hora de la lectura. Una consulta de facturación de solo lectura por proveedor cada 30 minutos; una clave de API normal nunca se envía a ningún sitio.
- **Almacén de claves API** — la app pide Touch ID o su contraseña al añadir, mostrar o borrar una clave. Las claves se guardan en el llavero de inicio de sesión y siguen sus reglas de acceso. Las claves de API normales nunca se envían a ningún sitio; una clave admin de facturación solo va al endpoint de facturación de su propio proveedor.

## Ajustes

Todo está en el menú **⚙︎**.

| Ajuste | Qué hace |
|---|---|
| Idioma | English, 한국어, 日本語, 简体中文 o Español. Sigue al sistema por defecto. |
| Apariencia | Seguir el sistema, Claro u Oscuro. En macOS 26 o posterior, los controles flotantes de la ventana principal (la barra de pestañas, la barra de acciones inferior y los botones secundarios) usan Liquid Glass; con **Reducir transparencia** activado (Ajustes del Sistema › Accesibilidad › Pantalla) son planos, como en el menú y en macOS 15. |
| Abrir al iniciar sesión | Arranca UsageSwitch al iniciar sesión. |
| Mostrar la cuenta en la barra de menús | Muestra el nombre de la cuenta de Claude actual junto al icono (los correos siguen ocultos). |
| Mostrar siempre los correos | Muestra los correos completos en lugar de ocultos. |
| Mostrar uso en la barra de menús | Muestra un límite junto al icono, por ejemplo *Semanal 25% restante*. Activado por defecto. |
| Uso en la barra de menús | Qué límite es. **Automático (el límite con menos restante)** usa un límite fijado o, si no hay, el que menos queda sin estar agotado; también puede elegir un límite de la lista. |
| Alertas de uso · Avisar al porcentaje usado | Envía una notificación de macOS cuando un límite supera el 70%, 80% (por defecto) o 90% usado. |
| Mostrar el indicador de Guía | El punto junto a **Guía** cuando hay una sugerencia lista. |
| Conexiones de uso | Enciende o apaga cada herramienta opcional; una herramienta apagada sale de la lista de uso. Solo lista herramientas encontradas en este Mac. |
| Borrar datos de aprendizaje | Elimina los archivos locales de aprendizaje de la Guía. |
| Mostrar la carpeta de datos en el Finder | Abre `~/Library/Application Support/com.jaysong.usageswitch/`. |
| Buscar actualizaciones… | Busca en el canal de actualizaciones cuando el actualizador está activado; si no, abre la página de versiones en su navegador. |

## Privacidad y seguridad

```mermaid
flowchart LR
    A["Buscar herramientas<br/>instaladas en este Mac"] --> B{"¿Herramienta<br/>opcional?"}
    B -- "Claude Code, Codex" --> D
    B -- "Grok Build (Cursor), Grok, Gemini,<br/>Antigravity, Devin, OpenCode, Copilot" --> C["Usted la activa<br/>(⚙︎ › Conexiones de uso)"]
    C --> D["Petición de uso de solo lectura<br/>a través del inicio de sesión de la herramienta"]
    D --> E["Conservar solo límites y plan<br/>ocultar correos, descartar respuestas"]
    E --> F["Menú · Detalles<br/>--cli usage"]
    F -. "solo si pulsa Cambiar" .-> G["Cambiar de cuenta"]
```

**UsageSwitch nunca:**

- cambia de cuenta, abre apps ni inicia sesión porque un límite esté bajo;
- envía peticiones a modelos ni ejecuta tareas — leer el uso no cuesta nada;
- cierra sesión en el servidor ni descifra las cookies de Claude;
- guarda ni registra los tokens que lee para el uso, ni los envía a ningún sitio que no sea el host de esa herramienta;
- envía analítica, telemetría ni informes de fallos, ni se actualiza en segundo plano.

**Qué almacena** — todo en `~/Library/Application Support/com.jaysong.usageswitch/`, legible solo por usted:
inicios de sesión de Claude Desktop guardados (aún cifrados exactamente como los guarda Claude), carpetas de Codex que añadió, ajustes, la última lectura de uso con correos ocultos y los archivos de aprendizaje de la Guía.

La lista completa de cada archivo leído, escrito y cada host contactado está en **[PRIVACY.md](PRIVACY.md)** (en inglés). Para informar de un problema de seguridad en privado, vea [SECURITY.md](SECURITY.md).

## Línea de comandos

El binario de la app también funciona como herramienta de línea de comandos con salida JSON.

```bash
APP=/Applications/UsageSwitch.app/Contents/MacOS/UsageSwitch

"$APP" --cli usage            # la última lectura de uso (JSON)
"$APP" --cli status           # cuentas de Claude guardadas y el estado de Claude
"$APP" --cli codex status     # cuentas de Codex
"$APP" --cli switch Work      # cambia Claude Desktop a la cuenta llamada "Work"
"$APP" --cli                  # lista todos los comandos
```

**Nuevo en 2.2.0:** `remove` y `codex remove` requieren `--yes` de confirmación — sin él salen con `needs_confirmation` (código 3) sin cambiar nada.

`--cli usage` imprime lo que la app leyó y guardó por última vez. No contacta con ninguna herramienta ni con la red, así que abra UsageSwitch una vez primero. Los correos siempre van ocultos.

<details>
<summary><b>Ejemplo de salida y un resumen de una línea con <code>jq</code></b></summary>

<br>

```json
{
  "ok" : true,
  "result" : {
    "accounts" : [
      {
        "accountRef" : "codex#1",
        "authentication" : "subscription",
        "id" : "codex#1",
        "label" : "al•••kim@example.com",
        "plan" : "prolite",
        "provider" : "codex",
        "readAt" : "2026-11-09T05:10:00Z",
        "state" : "ok",
        "toolVersion" : "0.166.0",
        "windows" : [
          {
            "durationMinutes" : 10080,
            "kind" : "weekly",
            "leftPercent" : 69,
            "resetsAt" : "2026-11-13T14:00:00Z",
            "usedPercent" : 31
          }
        ]
      },
      {
        "accountRef" : "current",
        "authentication" : "unknown",
        "id" : "gemini:current",
        "label" : "Gemini",
        "problem" : "notEligible",
        "provider" : "gemini",
        "readAt" : "2026-11-09T05:10:00Z",
        "state" : "unavailable",
        "windows" : []
      }
    ],
    "ageSeconds" : 42,
    "generatedAt" : "2026-11-09T05:10:00Z"
  }
}
```

`state` es `ok`, `notReporting`, `unavailable` o `failed`; `problem` indica la razón. Los IDs de cuenta son opacos y cambian de orden con la lista. `ageSeconds` indica cuántos segundos hace que la app guardó esta lectura; si es un valor grande, las cifras son antiguas. El `readAt` de cada cuenta es el momento en que se leyeron sus cifras: una cuenta cuya última lectura no obtuvo respuesta las conserva, todavía como `ok`, durante diez minutos.

```bash
"$APP" --cli usage | jq -r '.result.accounts[] | select(.state == "ok")
  | "\(.provider)\t\(.label)\t\([.windows[] | "\(.scope // .kind) \(.leftPercent | floor)% left"] | join(", "))"'
```

Los comandos que cambian algo (`switch`, `capture`, `enroll`, `remove`, `codex add`, …) imprimen el progreso en stderr y devuelven códigos de salida distintos de cero en caso de fallo. `switch` pide `--yes` cuando hay sesiones de Claude Code en marcha.
Un enlace `usageswitch://switch?id=<account-id>` inicia el mismo cambio que el botón, tras confirmarlo en la app.

</details>

## Preguntas frecuentes

<details>
<summary><b>¿Cambiará de cuenta por mí cuando me quede poco?</b></summary>

No. Las lecturas y sugerencias son solo para mostrar. Solo su clic (o un comando que ejecute) cambia, abre o inicia sesión.

</details>

<details>
<summary><b>¿Leer el uso cuesta algo o gasta mi cuota?</b></summary>

No. UsageSwitch no envía peticiones a modelos. Pide a cada herramienta su uso mediante comandos y endpoints de solo lectura.

</details>

<details>
<summary><b>Una herramienta que uso no está en la lista.</b></summary>

UsageSwitch solo lista una herramienta cuando encuentra su programa de línea de comandos en su `PATH` (o en las carpetas habituales de npm, bun y Volta), o su app en `/Applications` o `~/Applications`. Grok Build (Cursor), Grok, Gemini, Antigravity, Devin, OpenCode y GitHub Copilot además necesitan **⚙︎ › Conexiones de uso**.

</details>

<details>
<summary><b>¿Por qué una cuenta de Claude guardada dice "No vinculada a la cuota CLI"?</b></summary>

Los inicios de sesión de Claude Desktop no exponen el uso. Vincule un perfil de Claude Code con sesión en la misma cuenta — vea el [paso 3](#3-dé-a-las-cuentas-de-claude-guardadas-sus-propios-números-opcional). UsageSwitch nunca deduce el vínculo a partir de una dirección de correo.

</details>

<details>
<summary><b>Grok Build (Cursor) sigue diciendo que la sesión caducó.</b></summary>

UsageSwitch usa el inicio de sesión que `cursor-agent` guarda. Nunca renueva el token por sí mismo; cuando el guardado ha caducado, ejecuta `cursor-agent status` una vez para que cursor-agent renueve su propio inicio de sesión. Un `cursor-agent login` de navegador dura unos 60 días; un inicio de sesión con clave de API, una hora. Ejecute `cursor-agent login` y elija el inicio de sesión del navegador. Los **Detalles** de la fila tienen un botón **Iniciar sesión en Terminal** que lo ejecuta por usted.

</details>

<details>
<summary><b>Gemini muestra un mensaje en lugar de números.</b></summary>

Google ya no ofrece cuota de Gemini CLI para cuentas individuales y las movió a Antigravity. Active **Antigravity**: su límite *Gemini Models* es la misma cuota.

</details>

<details>
<summary><b>¿Es seguro usarla mientras comparto pantalla?</b></summary>

Los correos están ocultos en todas partes por defecto, incluida la barra de menús. El archivo de uso guardado y la salida de `--cli usage` siempre van ocultos, aunque elija **Mostrar siempre los correos**. Otras salidas CLI — `--cli status`, `--cli codex status`, `--cli switch` y `--cli capture` — imprimen el correo original de la cuenta.

</details>

<details>
<summary><b>¿UsageSwitch es de Anthropic, OpenAI u otro proveedor?</b></summary>

No. Es un proyecto independiente de código abierto y no está afiliado ni avalado por ninguno de ellos.

</details>

## Limitaciones

- El cambio de Claude Desktop depende de los archivos internos de Claude. Si una actualización de Claude los cambia, el cambio falla de forma segura y revierte hasta que se actualice UsageSwitch.
- Un inicio de sesión de Claude guardado puede caducar o ser revocado. Su fila la mostrará como **Caducada**.
- Las carpetas de Codex que guardan su sesión en el llavero (`cli_auth_credentials_store = "keyring"`) pueden aparecer como sin sesión.
- Las conexiones opcionales usan endpoints privados que pueden cambiar sin aviso.
- UsageSwitch muestra los límites que informa cada proveedor. Los saldos y facturas del proveedor no aparecen en la pestaña API salvo que se registre una clave admin de facturación — entonces el gasto real de Anthropic u OpenAI sustituye a las estimaciones locales.

## Desinstalación

1. Opcional: borre primero sus claves de API en la pestaña **API** — permanecen en el llavero tras la desinstalación.
2. Opcional: para cerrar sesión de las cuentas de Codex que añadió, elimínelas primero en la pestaña **Codex**.
3. Apague **⚙︎ › Abrir al iniciar sesión**, salga de UsageSwitch y muévalo a la Papelera.
4. Opcional: elimine `~/Library/Application Support/com.jaysong.usageswitch/`. Contiene sus inicios de sesión guardados, ajustes y las carpetas de Codex añadidas en UsageSwitch, así que conserve lo que aún necesite.

## Compilar desde el código fuente

Requiere Xcode 26 o posterior (el SDK de macOS 26) en macOS 15 o posterior.

```bash
swift build                    # compilación de depuración
./scripts/test.sh              # tests y un informe de cobertura
python3 scripts/check-l10n.py  # comprueba que los cinco idiomas tienen cada cadena
./scripts/bundle.sh            # build/UsageSwitch.app universal (Developer ID si está disponible, ad-hoc si no)
./scripts/vendor-drift.sh      # comprueba que las CLI instaladas siguen dando lo que la app lee (docs/vendor-drift.md)
```

Para probar la interfaz sin ninguna cuenta, ejecute el paquete con datos de demostración — nunca toca sus datos reales:

```bash
build/UsageSwitch.app/Contents/MacOS/UsageSwitch --ui-fixture usage-seven
```

`./scripts/readme-screenshots.sh` regenera todas las imágenes de este README, en los cinco idiomas, a partir de los mismos datos de demostración.

Las versiones se notarizan con `scripts/notarize.sh`, que necesita un perfil de llavero `NOTARY_PROFILE` existente. Una versión no puede usar el respaldo ad-hoc.
Los issues y pull requests son bienvenidos. Los cambios están en [CHANGELOG.md](CHANGELOG.md), y las notas de diseño en [DESIGN.md](DESIGN.md).

## Agradecimientos

Proyecto independiente de código abierto — no afiliado ni avalado por Anthropic, OpenAI, Anysphere (Grok Build, Cursor), xAI, Google, Cognition (Devin), GitHub o SST (OpenCode). Los nombres de productos pertenecen a sus propietarios.
Proyectos comunitarios relacionados: [CodexBar](https://github.com/steipete/CodexBar), [claudepot-app](https://github.com/xiaolai/claudepot-app), [claude-desktop-accounts](https://github.com/5eanxlee/claude-desktop-accounts), [Swivel](https://github.com/jspanji/Swivel), [claude-graft](https://github.com/aaditya-v-more/claude-graft).

## Licencia

[MIT](LICENSE) © 2026 Jay Song
