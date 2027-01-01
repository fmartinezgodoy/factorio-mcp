# Factorio MCP

Un copiloto para partidas individuales de Factorio 2.1. El servidor nativo en [Blood](https://github.com/anomalyco/blood) expone herramientas MCP por HTTP. Un mod Lua consulta el mundo y ejecuta las acciones mediante la [API de Factorio](https://lua-api.factorio.com/latest/classes/LuaHelpers.html#recv_udp). Ambos procesos se comunican por UDP local. No hace falta abrir un servidor multijugador ni editar el save.

> «Revisá mis hornos. Quiero 15 placas de hierro por segundo. Calculá cuántos necesito, buscá espacio visible y mostrame el costo antes de colocar nada».

Con la receta base y hornos de piedra, `plan_production` calcula 48 hornos y 15 minerales por segundo. El asistente propone la distribución. El juego valida cada ubicación y devuelve los materiales faltantes. Podés recibir el plano en el cursor, dejar fantasmas para los robots o pedirle al ingeniero de Codex que construya el conjunto con los materiales disponibles y una sola aprobación de obra.

## Jugar en macOS con Steam y Codex CLI

Probado con Factorio 2.1.28, Blood 0.0.30, Apple Silicon y Codex CLI. Instalar Blood y las herramientas de desarrollo de Apple si vas a compilar desde el código fuente. La primera compilación descarga las dependencias oficiales de Blood fijadas en `package.lock`.

1. Con Factorio cerrado, entrá al repositorio y ejecutá `./play --check`. Compila si falta el binario, genera una clave local y muestra las opciones de lanzamiento con la ruta exacta.
2. En Steam, abrí **Factorio → Propiedades → General → Opciones de lanzamiento**. Agregá la línea que comienza con `--mod-directory`. Conservá las opciones previas compatibles. Esa carpeta separa el mod de tu directorio habitual de mods.
3. Iniciá Factorio y verificá que **Factorio MCP Copilot** esté activo. Creá una partida nueva. Los [logros de partidas con mods](https://wiki.factorio.com/Achievements) se registran por separado y no se sincronizan con Steam.
4. Ejecutá `./play --pair`. Copia la clave al portapapeles. Pegala en **Ajustes de mods → Por jugador → Clave de vinculación local** y aplicá los cambios. Volvé al personaje y dejá correr el juego.
5. Ejecutá `./play --chat` y dejá la terminal abierta. Pulsá **⌘I** en Mac (**Ctrl+I** en Windows y Linux) o hacé clic en la nube de Codex debajo del minimapa, cerca del borde derecho. Hacé clic en el campo de texto, escribí «¿Qué tengo en el inventario y qué estoy investigando?» y pulsá Enter. Para detener el puente usá Ctrl+C en la terminal.

Las veces siguientes alcanza con abrir la partida y ejecutar `./play --chat`. Para usar la interfaz de terminal seguí usando `./play` sin argumentos. Elegí una de las dos por vez. Después de actualizar el código, recompilá con `blood build -o ./copilot` y reiniciá el juego. Para volver a tu configuración habitual, quitá de Steam las dos opciones que agregaste antes de abrir otra partida. El directorio de partidas guardadas se comparte.

## Ingeniero de Codex

Funciona por defecto en partidas individuales. Podés seguir jugando mientras Codex fabrica, construye o desmonta en otra parte de la superficie. Probá con «Ampliá la mina del norte, usá las cintas de los cofres y fabricá a mano las que falten».

El ingeniero aparece al ejecutar su primer pedido físico. Es azul, lleva el nombre Codex y conserva su mochila y su cola en la partida. Cada superficie tiene su propio ingeniero para mantener separados los recursos. Comparte tu equipo y sus investigaciones. Está desarmado, fuera de la selección militar automática y protegido contra daño. No bloquea el paso.

**Abastecimiento automático.** La aprobación de fabricación u obra incluye la búsqueda de los materiales necesarios. El mod vuelve a comprobar las existencias al ejecutar y toma solo lo que falta en este orden.

1. La mochila del ingeniero.
2. Los cofres normales, de almacenamiento y proveedores de tu equipo en zonas exploradas de esa superficie. Se excluyen los solicitadores, los búfer, los inoperables y los marcados para desmontar. Tampoco se vacían máquinas, vehículos ni vagones.
3. Tu inventario principal. Si hace falta, Codex vuelve hasta vos y toma el faltante sin una consulta adicional.

Se consumen objetos reales de calidad normal. La previsualización y las consultas no retiran nada. Los materiales recuperados y los sobrantes quedan con Codex. Para recibirlos, escribí `/codex-return` en la consola de Factorio. Si te falta espacio, Codex conserva el resto. La cola sigue corriendo.

**Trabajo remoto.** El ingeniero se teletransporta dentro de zonas ya exploradas, incluso sin cobertura de radar actual. Para un lote extenso puede hacer varias paradas con una aprobación. Se comprueban el terreno, las colisiones, el alcance y la identidad de cada objetivo de desmontaje. Tu posición, tu cursor, tu cola y tu TP de emergencia se mantienen independientes. Si estás ocupando una casilla necesaria, liberala para poder construir.

Para volver al modo clásico, desactivá **Ajustes de mods → Por jugador → Ingeniero independiente de Codex**. El cambio invalida las propuestas pendientes. Podés recuperar el contenido de su inventario incluso en modo clásico.

## Chat dentro del juego

El mismo atajo minimiza el panel al ícono y lo restaura en el último mensaje, con el borrador y la posición del panel intactos. Si hay una aprobación pendiente, muestra primero el encabezado de la solicitud. Al abrir con el teclado, el campo de texto espera un clic para que puedas volver a pulsar el atajo enseguida. Al abrir desde el ícono podés escribir directamente. Para cambiar el atajo, buscá **Mostrar o minimizar el chat de Codex** en **Ajustes → Controles**. Podés mover el panel por la barra de título, cerrarlo y seguir jugando. El botón muestra un aviso si llegó una respuesta mientras estaba minimizado o cerrado. Se procesa un mensaje por vez. El juego debe estar corriendo para intercambiar datos. Los mensajes tienen un límite de 1600 bytes y las respuestas se recortan a 6000 bytes como máximo.

- **Sesión por partida.** El primer envío en una partida nueva crea un hilo local de Codex llamado **Factorio · …**. El panel y la app comparten ese hilo. Los envíos desde el juego usan `codex exec resume` y el puente consulta el historial con [Codex App Server](https://learn.chatgpt.com/docs/app-server).
- **Historial.** El save contiene los últimos 12 mensajes y una clave de asociación. Las copias de un save ya vinculado comparten hilo en la misma Mac. La relación con el ID de Codex se guarda localmente en `threads/` junto a la clave de vinculación. El historial completo lo gestiona la CLI. Al compartir el save también compartís los mensajes visibles.
- **Acceso.** Usá una CLI autenticada (`codex login status`). Los mensajes y los resultados consultados se envían a Codex con tu cuenta. Cada turno iniciado desde el juego se ejecuta con configuración aislada, sin herramientas de shell ni apps y con el MCP local. Los pedidos de cambio se revisan dentro del juego. Para limitar el chat a consultas, ejecutá `FACTORIO_MODE=advisor ./play --chat`.
- **Interrupciones.** Un turno vence después de cuatro minutos de ejecución de la CLI. Si recargás, se descarta el envío pendiente y el mod rechaza las acciones de ese turno. Revisá el estado del juego antes de pedir que se repita un cambio.

### Aprobar un pedido

Con `./play --chat`, cuando Codex propone colocar fantasmas, darte un plano, fabricar a mano, construir, desmontar estructuras, cancelar fantasmas, teletransportarte o evaluar Lua, el panel muestra la acción y sus parámetros. Si está minimizado, el ícono muestra un aviso. Abrilo con **⌘I**. Revisá la superficie, las posiciones, las orientaciones y las recetas o, para Lua, el código completo. Elegí **Aprobar** o **Rechazar** con el botón izquierdo. Escribir «sí» o pulsar Enter no alcanza. Una aprobación vale una sola vez para ese pedido. Los robots pueden empezar a construir apenas se colocan los fantasmas.

El contador da hasta 50 segundos a velocidad normal. Si se pierde la conexión, cambiás de personaje o superficie, o recargás la partida, el pedido puede vencer antes. El puente deja de esperar tras 55 segundos de reloj. Ante un error después de aprobar, inspeccioná el mundo antes de pedir otro intento.

**Construcción por lote.** Pedí «Revisá lo que ya está construido y colocá todas las piezas faltantes en un solo lote». El panel muestra el total por tipo y cada posición y orientación. El chat acepta una propuesta de construcción física por turno, con hasta 128 piezas dentro de 8192 bytes. Se verifica el plano entero antes de pedir aprobación y al ejecutar. Para empezar hacen falta los materiales y espacio para colocar las piezas. En modo clásico también necesitás el cursor vacío.

**Posicionamiento en modo clásico.** Si te falta alcance o estás parado sobre la obra, el agente puede incluir un TP en el lote de construcción o desmontaje. El mod busca un lugar libre y visible en la misma superficie desde donde puedas alcanzar todo el lote. El panel muestra el destino junto a las piezas. Si rechazás el pedido, te quedás donde estás. Si aceptás, se verifica otra vez el destino y quedás en la nueva posición después del trabajo. Tenés que estar a pie. Este TP funciona aunque se esté recargando el de emergencia y conserva el tiempo de recarga. Si no hay una posición común, dividí la obra por zonas o usá fantasmas.

Si el motor rechaza una colocación durante la ejecución, el lote se detiene. Las piezas ya instaladas se conservan. Revisá `placed`, `complete`, `consumed` y, si corresponde, `failed_index` antes de preparar lo que falta.

**Fabricación manual.** Probá con «Construí esta línea y fabricá a mano lo que falte». El agente puede pedirte una aprobación para agregar varias recetas a la cola de Codex o, en modo clásico, a la tuya. Después de fabricar, la construcción se aprueba por separado. Factorio reserva los ingredientes del inventario, agrega los pasos intermedios y usa el tiempo normal. Para tres cintas amarillas se ejecuta dos veces la receta y obtenés cuatro. Las placas que requieren un horno siguen necesitando fundición.

Codex comprueba los ingredientes del conjunto antes de abastecerse. En el modo clásico cada receta se comprueba por separado. Si varias compiten por los mismos materiales, el pedido puede detenerse a mitad de camino. Lo que ya entró en la cola sigue su curso. `complete` indica que todo entró en la cola. Para saber si terminó, consultá `inspect_crafting` y el inventario.

**Reemplazar una instalación.** Podés pedir «Desmontá las perforadoras viejas, construí sobre los fantasmas de esta etapa y dejá los demás para después». El retiro y la construcción se aprueban por separado, una vez por lote. Para desmontar hace falta espacio en el inventario del ingeniero. En modo clásico andá a pie y dejá espacio en el tuyo. El mod verifica la identidad de cada objetivo y el alcance antes de mostrar el pedido y al aprobar. Usa la acción de minado del personaje, incluso para las estructuras que colocaste vos. Revisá antes el contenido de las máquinas y vaciá los fluidos que quieras conservar. Cancelar un fantasma no devuelve materiales. Si Factorio interrumpe el retiro, lo ya desmontado se mantiene. Revisá `removed`, `complete` y `failed_index` antes de continuar.

Podés construir directamente sobre un fantasma de tu equipo si coinciden el nombre, el centro, la orientación y la calidad normal. Se consume la pieza del inventario. Para cambiar de pieza u orientación, cancelá primero el fantasma incompatible. Los planos con receta explícita y las cintas subterráneas requieren una ubicación libre.

### Escribir desde Codex en Mac

1. Mantené abierto `./play --chat` y pulsá **Codex ↗** en el panel. El botón [abre el hilo asociado](https://learn.chatgpt.com/docs/reference/commands) en la app de escritorio. Para partidas con un hilo antiguo de `exec`, la primera apertura crea una copia normal con su historial y usa esa copia en adelante. Conserva el original.
2. Escribí en ese hilo de la app. Al terminar el turno, el texto de tu mensaje y la respuesta final llegan a la partida, incluso con el panel minimizado. El puente revisa los últimos turnos cada pocos segundos. No copia imágenes, llamadas a herramientas ni comentarios de progreso. El panel conserva hasta seis intercambios recientes y recorta los textos largos. No compartas datos sensibles en el hilo si vas a distribuir el save.
3. Para volver a escribir desde Factorio, esperá a que termine el turno de la app. Codex admite un solo escritor por hilo. Si la app sigue reteniendo la sesión, cerrá el hilo o salí de la app y volvé a enviar el borrador después de revisar la partida. El puente no reenvía automáticamente un mensaje fallido.

La app de escritorio usa sus propios permisos y herramientas. Compartir el historial no registra el MCP de Factorio en la app. Para inspeccionar el mundo o pedir acciones con aprobación en el juego, enviá el pedido desde el panel. Si el puente está apagado o la partida en pausa, la sincronización espera a que vuelvan a estar disponibles. El botón de escritorio usa `/usr/bin/open` en macOS.

## Permisos

| Comando | Herramientas habilitadas en el servidor |
| --- | --- |
| `FACTORIO_MODE=advisor ./play` | Inspección de la partida y la cola manual, cálculo y previsualización |
| `FACTORIO_MODE=architect ./play` | Lo anterior más entrega de planos y colocación de fantasmas |
| `./play` | Modo `builder` por defecto. Suma fabricación manual, construcción, desmontaje, cancelación de fantasmas, posicionamiento y TP de emergencia |
| `FACTORIO_ALLOW_LUA=1 ./play` | Agrega Lua de lectura al modo elegido. Requiere además la opción del mod |

Con `./play --chat` las herramientas sujetas a revisión llevan el prefijo `request_` y se ofrecen solo si el modo las permite. La CLI permite presentar esas solicitudes sin pedir otro diálogo en la terminal. El mod conserva los argumentos originales en memoria hasta el clic y vuelve a validar el mundo al ejecutar. Una versión anterior del mod rechazará las solicitudes.

Con `./play` o un cliente MCP externo, los nombres de la tabla se usan directamente. La aprobación corresponde al cliente. Las herramientas con `confirm` exigen el booleano `true`. Para restringir el acceso de un agente, elegí el modo adecuado antes de iniciar el proceso. No compartas la clave con programas ajenos. Quien tenga acceso directo a UDP y a la clave puede saltarse el catálogo HTTP. Las reglas del juego se comprueban también en Lua.

## Herramientas

| Herramienta | Argumentos y efecto |
| --- | --- |
| `inspect_inventory` | Posición, superficie, tick, objetos por calidad y cooldown del jugador |
| `inspect_engineer` | Modo independiente (`enabled`), presencia, posición, inventario y tamaño de la cola de Codex en esta superficie |
| `inspect_crafting` | `recipes` opcional con hasta 16 nombres. Muestra la cola del trabajador activo, las unidades en cola sin contar intermedios (`queued_items`) y las que podrías fabricar ahora por receta (`craftable_items`, estimación hasta el límite del pedido en modo independiente). `wait_seconds` opcional de 0 a 15 para esperar a que se vacíe la cola |
| `craft_items` | `confirm` y `items` con 1 a 16 entradas de `recipe` y `count` (de 1 a 1000 unidades de salida adicionales por receta). Admite recetas manuales desbloqueadas de un producto y cantidad fija. En el chat se llama `request_craft_items` |
| `inspect_area` | `x` e `y` opcionales, `radius` de 1 a 32 y filtro `name`. Devuelve entidades propias y neutrales en áreas exploradas (visibles en modo clásico) con `unit_number` cuando existe. Los fantasmas tienen `name="entity-ghost"` y el nombre de la pieza en `ghost` |
| `inspect_machine` | `x`, `y`. Estado, energía, inventarios, fluidos y receta según corresponda |
| `research` | `recipe` o `technology` opcionales. Sin filtros devuelve progreso y opciones |
| `production` | `item`. Producción y consumo por minuto en la superficie actual, calidad normal |
| `plan_production` | `machine`, `recipe`, `product`, `per_second`. Capacidad teórica e insumos. Supone suministro continuo, sin módulos, bonus, combustible ni transporte |
| `preview_blueprint` | `entities`. Valida el plano, cuenta los fantasmas compatibles, calcula el costo, las paradas y los faltantes (`missing_from_inventory`) y exporta una cadena si cabe en 4096 bytes. En modo independiente incluye las existencias del ingeniero, de los cofres y del jugador |
| `deliver_blueprint` | `entities`. Entrega el plano al cursor vacío |
| `place_ghosts` | `entities`, `confirm`. Conserva los fantasmas compatibles (`existing_ghosts`) y coloca los faltantes (`placed`). Verificá `complete`. Los robots pueden empezar en el acto |
| `remove_entities` | `confirm` y `entities` con 1 a 64 objetivos de tu equipo. Por cada uno enviá `unit_number`, `x`, `y`, `name` y `ghost` booleano. Para un fantasma usá `ghost=true` y copiá en `name` el valor de `ghost` de la inspección. Codex se posiciona automáticamente. En modo clásico `auto_position=true` permite el TP del jugador. En el chat se llama `request_remove_entities` |
| `build_entities` | `entities` con `name`, `x`, `y` y `direction` opcional por pieza, y un único `confirm` para todo el lote. Codex se posiciona automáticamente. En modo clásico `auto_position=true` permite el TP del jugador. En el chat se llama `request_build_entities` |
| `build_entity` | Solo para clientes externos y terminal. `name`, `x`, `y`, `direction` opcional y `confirm`. Consume un ítem normal dentro del alcance del trabajador activo |
| `teleport` | `x`, `y`, `confirm`. Destino visible y libre en la misma superficie, fuera de vehículos. Cada salto exitoso inicia 108 000 ticks de espera guardados por jugador, 30 minutos a 60 ticks/s. La pausa detiene el reloj |
| `run_lua` | `code`, `confirm`. Desactivada por defecto. Hasta 512 bytes y 100 tokens sobre copias de datos de jugador, inventario e investigación |

### Planos y Lua

Usá identificadores internos y centros absolutos de casilla. Para dimensiones impares usá medio entero y para pares un entero. Las direcciones norte, este, sur y oeste corresponden a 0, 4, 8 y 12. Ejemplo de entrada para `preview_blueprint` en terreno despejado y visible.

```json
{
  "entities": [
    {"name": "transport-belt", "x": 6.5, "y": 1.5, "direction": 4},
    {"name": "transport-belt", "x": 7.5, "y": 1.5, "direction": 4}
  ]
}
```

Se admite `recipe` en ensambladoras y `belt_type` en cintas subterráneas. Límite de 128 entidades en 256 × 256 casillas y 8192 bytes por paquete, incluyendo cabeceras de la aplicación. Dividí planos grandes. Se exigen recetas estándar desbloqueadas con el mismo nombre que el objeto. Los diseños especiales, los circuitos cableados y la configuración de trenes quedan fuera del formato. El recurso MCP `factorio://blueprints/guide` explica las convenciones al agente.

El Lua excepcional admite variables locales separadas con punto y coma, operaciones aritméticas, comparaciones, `ceil`, `floor`, `sqrt` y `abs`. Ejemplo para calcular cuántos pares de placas tenés. Los nombres de ítem suman todas las calidades.

```lua
local plates = inventory["iron-plate"] or 0; return floor(plates / 2)
```

El entorno solo expone esas funciones y datos de `player`, `research` e `inventory`. Rechaza bucles, acceso a `game` y cambios del mundo. Desactivá el ajuste del mod cuando termines.

## Otros clientes MCP

Compilá con `blood build -o ./copilot`. Configurá en el cliente Streamable HTTP la URL `http://127.0.0.1:8765/mcp` y autenticación Bearer con la misma clave del mod. Iniciá `./copilot` con `FACTORIO_TOKEN` en el entorno. Usá una clave aleatoria exclusiva de 24 a 128 caracteres ASCII imprimibles sin espacios. El lanzador guarda la suya en `~/Library/Application Support/factorio-mcp/token` o bajo `$XDG_CONFIG_HOME` si está definido. Los ajustes de Factorio son legibles por otros mods. Usá solo mods de confianza y mantené ambos puertos en loopback.

Los puertos se cambian con `MCP_PORT` y `FACTORIO_PORT`. El segundo debe coincidir con `--enable-lua-udp 34199` en Steam. Si el usuario pausa el juego o está en una cinemática, el servidor puede agotar su espera de tres segundos. **Una acción pendiente todavía puede ejecutarse al volver al juego.** Inspeccioná el estado antes de reenviarla. Si ves `truncated`, reducí el radio o filtrá por nombre.

## Desarrollo

Leé [AGENTS.md](AGENTS.md) para la arquitectura por verticales. Los tests de Python usan la biblioteca estándar y escenarios temporales con configuración y mods aislados. El test de chat usa además la CLI de Codex 0.177.4 con un proveedor local de respuestas simuladas y una cuenta de prueba sin credenciales. Las pruebas de Lua con dobles se pueden correr por separado con `lua tests/mod.lua` en Lua 5.2.

```sh
blood check
blood lint
blood test
blood build -o ./copilot
export FACTORIO_BIN="$HOME/Library/Application Support/Steam/steamapps/common/Factorio/factorio.app/Contents/MacOS/factorio"
python3 tests/live_game.py
python3 tests/http_game.py
python3 tests/chat_game.py
python3 tests/engineer_game.py
```
