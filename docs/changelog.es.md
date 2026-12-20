# Registro de cambios

Cada cambio que importa a quien usa USB Audio, del más nuevo al más viejo.  En inglés: [CHANGELOG.md](../CHANGELOG.md).

## [Sin publicar]

- Se añadió la compatibilidad ALSA experimental para la salida nativa de LG en configuraciones revisadas de webOS 26.  Los dispositivos compatibles usan la salida nativa habitual.  La conversión pide permiso antes de reiniciar el audio.
- La reanudación opcional al arrancar usa el dispositivo USB autorizado.  Tras una desinstalación o sustitución externa, la copia de recuperación puede restaurar el sonido original.  Desactiva la compatibilidad antes de actualizar.
- En el C3 probado, el volumen USB volvió a 10 al reactivar manualmente tras reiniciar sin permiso de arranque y al elegir Reanudar tras arrancar sin el receptor USB.  El arranque automático y las reconexiones normales mantuvieron el volumen.

## [1.3.0] - 2026-12-15

### Added

- **Solo USB en webOS 26 conserva el volumen del televisor.**  Donde LG ofrece salida de auriculares sin conector (webOS 26), Solo USB ahora pasa la Salida de sonido ahí: los altavoces del televisor se callan, el volumen del mando y la barra de volumen de LG siguen funcionando, y Seguir el volumen del televisor los sigue.  La salida anterior vuelve al desconectar el dispositivo o al desactivar Solo USB.  Los televisores más antiguos, y aquellos donde una barra de sonido recupera la Salida de sonido, siguen usando el volumen 0.  Gracias a akc231 por descubrirlo (#5).

### Fixed

- **Volumen USB en DAC con control de volumen propio.**  El porcentaje se aplicaba a los pasos de volumen brutos del dispositivo, así que en un DAC con cerca de 1 dB por paso casi todo el rango quedaba en silencio (30% era -89 dB en un Topping D10s).  Ahora es la misma curva que el volumen propio del copiador: 100% es 0 dB y cada 10% son 4 dB.  Gracias a akc231 (#5).
- **Las notas largas se desplazan.**  En la vista previa de la actualización, en Novedades y en los resultados largos, ▲ ▼ del mando (o la rueda del puntero) desplazan el texto más alto que su recuadro, y un degradado indica que hay más.  Antes, el resto quedaba cortado.

## [1.2.0] - 2026-12-14

### Added

- **Solo USB.**  Altavoces + USB sin los altavoces: mientras el dispositivo USB está conectado, el volumen del televisor baja a 0, así que sus altavoces o la barra de sonido se callan, y el dispositivo USB sigue sonando a su nivel (la copia se toma antes del volumen del televisor).  El volumen vuelve al desconectar el dispositivo, al desactivar Solo USB o al apagar el sonido USB.  No silencia (LG deja el icono de silencio en pantalla) ni cambia la Salida de sonido (una barra de sonido en HDMI(ARC) la recupera).  Un interruptor en la pestaña Sonido, o `set usbonly on`.

### Fixed

- **El copiador funciona en el televisor.**  En 1.1.x se compilaba con el tiempo de 64 bits que usan por defecto los compiladores nuevos.  Eso cambia el tamaño de sus llamadas de sonido y los kernels de LG las rechazan, así que Altavoces + USB volvía a `alsaloop`, que podía sonar demasiado lento o rápido.  Ahora se compila con tiempo de 32 bits, como los programas del propio televisor, y arranca la fuente él mismo.  Probado en un LG C2: sincronizado, sin cortes, cerca del 6% de un núcleo.
- **Se saltan las fuentes a velocidad equivocada.**  Algunas fuentes de LG van al doble de velocidad cuando la Salida de sonido no es USB.  Una fuente a más de 1,5 veces o a menos de la mitad de la velocidad correcta ahora se marca y se usa la siguiente.
- **El reloj del copiador.**  El retardo USB se sobrestima en los televisores LG, lo que dejaba la corrección del reloj en su límite.  Ahora el objetivo es el retardo medido en el primer segundo.
- **Copiador en silencio en algunos dispositivos.**  En un dispositivo con control de volumen propio, el volumen propio del copiador se quedaba en silencio.
- **Al devolver el sonido.**  El silencio antes de cambiar la Salida de sonido usaba un campo equivocado de `master/muteVolume`, así que el televisor no se silenciaba durante el cambio.
- **Sin avisos del kernel.**  El copiador ya no pregunta a los dispositivos de captura de LG qué formatos aceptan, lo que provocaba avisos del kernel de su controlador.

## [1.1.1] - 2026-12-14

### Fixed

- **Los formatos de un DAC, sin ruido.**  Un DAC que también reproduce DSD mostraba "SPECIAL" entre sus formatos en la app y en el informe (como el SMSL SU-1 del #3).  Ahora solo muestra los formatos reales, como "S32_LE DSD_U32_BE".

## [1.1.0] - 2026-12-13

### Added

- **Altavoces + USB.**  Una segunda forma de llevar el sonido a un dispositivo USB: el televisor sigue sonando por su propia Salida de sonido, y una copia del sonido va al dispositivo USB.  Es lo que USB Audio usa en televisores sin la salida USB de LG (webOS 4 a 6), y se puede elegir en cualquier televisor en **Salida**.  La app tiene las filas **Volumen USB** y **Retardo de audio** (◀ ▶ en el mando), y **Buscar el sonido del TV**, que escucha cada fuente de sonido del televisor mientras algo suena.  El volumen se guarda para cada dispositivo USB y empieza en el 30 %.  Reproduce con `alsaloop`, que mantiene sincronizados los relojes del televisor y del dispositivo, o con `arecord` y `aplay` donde `alsaloop` no funciona, y solo detiene los procesos que inició.  Se basa en la idea de copia de webos-usb-dac-audio y en la fuente `hw:0,13` que documentó webos-audiostream-remote.  Aún no se ha probado en un televisor: un informe ayuda.
- **Controles de Altavoces + USB.**  **Seguir el volumen del TV**: el volumen y el silencio del mando mueven también el volumen USB, unos dB fijos por cada paso (**Paso al seguir**, 2 dB si no se cambia), desde donde estaba.  El **Retardo de audio** y los canales se guardan para cada dispositivo USB, la copia sube de volumen poco a poco en vez de empezar fuerte, y si se corta una y otra vez, USB Audio sube el retardo por sí mismo y lo avisa.
- **El copiador.**  Altavoces + USB suena con el copiador propio de USB Audio (`uacopy`, código en `copier/`): 32 bits del televisor donde los ofrece, procesamiento de 64 bits, los relojes del televisor y del dispositivo sincronizados con un remuestreador de alta calidad en vez de perder o repetir muestras, y dither hasta la profundidad de bits del dispositivo.  Medido: -157 dB de distorsión y ruido directo, -125 dB igualando relojes a 500 ppm, y plano a ±0,01 dB de 20 Hz a 20 kHz (`copier/measure.py`, que ejecuta la CI).  `alsaloop` queda como respaldo.
- **La pestaña Ajustes.**  Para Altavoces + USB, guardado para cada dispositivo USB: un **Ecualizador** (Plano, Graves, Agudos, Voz clara, Cine, Música, Sonoridad, cinco bandas propias, o un perfil de auriculares de AutoEQ con `set eqfile`), **Refuerzo** de hasta +12 dB con un limitador que nunca satura, **Balance**, **Modo nocturno**, **Canales**, **Paso al seguir**, **Límite de volumen** y **Calidad del sonido**, que muestra los formatos, la sincronía de relojes y los cortes mientras suena.  Los ajustes cambian mientras suena, sin cortes.
- **Fuentes comprobadas por velocidad.**  Algunas fuentes de sonido del televisor solo funcionan mientras LG las usa, y dan un hilo que suena demasiado lento.  Buscar el sonido del TV las salta, y la copia pasa sola a la siguiente fuente si una se ralentiza.  `measure` muestra el formato, la velocidad y los bits reales de cada fuente.
- **DAC y auriculares que no aceptan sonido de 16 bits.**  La salida USB de LG solo envía 16 bits, así que un dispositivo que solo acepta 24 o 32 bits se queda en silencio (issues #3 y #4).  Ahora USB Audio lee los formatos que acepta el dispositivo, lo indica en la app, en `status` y en el informe, y "on" usa Altavoces + USB para ese dispositivo, que suena en él con su propia profundidad de bits.  Gracias a alex-martel y akc231 por encontrarlo.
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
