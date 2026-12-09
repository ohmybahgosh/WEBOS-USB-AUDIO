# Registro de cambios

Cada cambio que importa a quien usa USB Audio, del más nuevo al más viejo.  En inglés: [CHANGELOG.md](../CHANGELOG.md).

## [1.1.0] - 2026-12-09

### Added

- **Altavoces + USB.**  Una segunda forma de llevar el sonido a un dispositivo USB: el televisor sigue sonando por su propia Salida de sonido, y una copia del sonido va al dispositivo USB.  Es lo que USB Audio usa en televisores sin la salida USB de LG (webOS 4 a 6), y se puede elegir en cualquier televisor en **Salida**.  La app tiene las filas **Volumen USB** y **Retardo de audio** (◀ ▶ en el mando), y **Buscar el sonido del TV**, que escucha cada fuente de sonido del televisor mientras algo suena.  El volumen se guarda para cada dispositivo USB y empieza en el 30 %.  Reproduce con `alsaloop`, que mantiene sincronizados los relojes del televisor y del dispositivo, o con `arecord` y `aplay` donde `alsaloop` no funciona, y solo detiene los procesos que inició.  Se basa en la idea de copia de webos-usb-dac-audio y en la fuente `hw:0,13` que documentó webos-audiostream-remote.  Aún no se ha probado en un televisor: un informe ayuda.
- **Controles de Altavoces + USB.**  **Seguir el volumen del TV**: el volumen y el silencio del mando mueven también el volumen USB, unos dB fijos por cada paso (**Paso al seguir**, 2 dB si no se cambia), desde donde estaba.  El **Retardo de audio** y los canales se guardan para cada dispositivo USB, la copia sube de volumen poco a poco en vez de empezar fuerte, y si se corta una y otra vez, USB Audio sube el retardo por sí mismo y lo avisa.
- **El copiador.**  Altavoces + USB suena con el copiador propio de USB Audio (`uacopy`, código en `copier/`): 32 bits del televisor donde los ofrece, procesamiento de 64 bits, los relojes del televisor y del dispositivo sincronizados con un remuestreador de alta calidad en vez de perder o repetir muestras, y dither hasta la profundidad de bits del dispositivo.  Medido: -157 dB de distorsión y ruido directo, -125 dB igualando relojes a 500 ppm, y plano a ±0,01 dB de 20 Hz a 20 kHz (`copier/measure.py`, que ejecuta la CI).  `alsaloop` queda como respaldo.
- **La pestaña Ajustes.**  Para Altavoces + USB, guardado para cada dispositivo USB: un **Ecualizador** (Plano, Graves, Agudos, Voz clara, Cine, Música, Sonoridad, cinco bandas propias, o un perfil de auriculares de AutoEQ con `set eqfile`), **Refuerzo** de hasta +12 dB con un limitador que nunca satura, **Balance**, **Modo nocturno**, **Canales**, **Paso al seguir**, **Límite de volumen** y **Calidad del sonido**, que muestra los formatos, la sincronía de relojes y los cortes mientras suena.  Los ajustes cambian mientras suena, sin cortes.
- **Fuentes comprobadas por velocidad.**  Algunas fuentes de sonido del televisor solo funcionan mientras LG las usa, y dan un hilo que suena demasiado lento.  Buscar el sonido del TV las salta, y la copia pasa sola a la siguiente fuente si una se ralentiza.  `measure` muestra el formato, la velocidad y los bits reales de cada fuente.
- **Sin sustos de volumen al salir del USB.**  LG devuelve la otra salida con el volumen que tenía allí.  Ahora USB Audio silencia primero, cambia, baja el volumen del televisor a 10 si estaba más alto (`set safevol`) y quita el silencio.

## [1.0.4] - 2026-12-01

### Added

- **webOS 26.**  LG movió el interruptor en webOS 26: allí el servicio de sonido lo lee de systemprofile, no de configd, así que 1.0.3 no podía activarlo (gracias a exkc por señalarlo).  En webOS 26, USB Audio ahora copia la carpeta de systemprofile a la RAM, añade un archivo de ajuste a la copia y monta la copia sobre la carpeta.  Los archivos de LG nunca cambian, desactivarlo desmonta la copia, y un reinicio sin la app deja un televisor de fábrica.  Elige el método según lo que lee el servicio de sonido del televisor, así que webOS 22 a 25 siguen con el método de configd.  Probado con el firmware webOS 26 del C2, y el propio ajuste en un televisor con webOS 25, pero todavía no en un televisor con webOS 26: un informe de uno ayudaría.

### Fixed

- **Acerca de ya no se corta.**  La pestaña Más ahora se desplaza con el foco cuando sus filas no caben, así que la última fila se ve entera.

## [1.0.3] - 2026-12-01

### Added

- **Crédito a exkc.**  Acerca de USB Audio ahora agradece a exkc, cuyo hackprofiles encontró primero el bloqueo de audio USB de LG, por otro camino.

## [1.0.2] - 2026-11-29

### Added

- **Informes desde el teléfono.**  Ayuda e informe tiene dos códigos QR, un informe del televisor y un informe de error.  Escanea uno y el formulario de GitHub se abre en tu teléfono con el modelo, las versiones, el dispositivo USB y el informe de este televisor ya puestos.  No se envía nada hasta que lo publiques.

## [1.0.1] - 2026-11-29

### Fixed

- **Los resultados ya no cortan palabras.**  En el cuadro de resultados de la app, una línea larga ahora se divide entre palabras, así que "Dispositivo USB" ya no se parte en dos líneas.

## [1.0.0] - 2026-11-29

### Added

- **Activa la salida de sonido USB oculta de LG.**  Auriculares USB, altavoces USB y DAC USB reproducen el sonido del televisor, desde el propio menú de LG Configuración > Sonido > Salida de sonido > Usar altavoz con cable > Dispositivo USB, con el cambio automático, los botones de volumen y la sincronización de labios de LG.
- **No instala ni reemplaza nada.**  Añade un nombre a la lista de funciones de LG con el propio servicio de ajustes de LG, en cada inicio, y no deja ninguna copia guardada, así que un inicio sin la app es un televisor de fábrica.
- **Primero devuelve el sonido.**  Al desactivarlo, el sonido vuelve a la salida que tenías antes, para que nada se quede en silencio.
- **Tu salida vuelve tras desconectar.**  Al desconectar el dispositivo USB, LG a veces elige solo los altavoces del televisor.  USB Audio vuelve a poner la salida que tenías, barra de sonido por HDMI(ARC) incluida, en menos de un segundo.
- **Sonido de prueba.**  Un tono de 3 segundos, en ambos lados, solo izquierdo o solo derecho.
- **Convive con TiviBro**, que puede activar el mismo interruptor: ninguno lo desactiva mientras el otro todavía lo usa.
- **Se actualiza sola** desde versiones firmadas, con las novedades antes y después.
- **En English, Español y Русский.**  La app sigue el idioma del menú del televisor, o el que elijas en Más > Idioma.
- **Ayuda desde el teléfono.**  Ayuda e informe prepara un informe corto y muestra un código QR a GitHub Discussions del proyecto.
