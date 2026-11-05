# Samsung TV: evidencia y cobertura propuesta

Las instalaciones y mediciones históricas se hicieron antes del cambio de marca. La validación de NEXO usa su nuevo ID y se registra por separado.

Consulta documental: **4 de noviembre de 2026**. Alcance: televisores de consumo Samsung Smart TV. Las APIs de Hospitality/Signage que aparecen en algunas páginas compartidas no se consideran disponibles por ese motivo en un TV comercial.

## Tres mínimos diferentes

- **Suelo técnicamente viable: Tizen 2.3**, mediante cliente web ES5 empaquetado y AVPlay. La disponibilidad de la API desde 2.3 respalda esta hipótesis de ingeniería. La compatibilidad requiere pruebas por equipo y formato. [AVPlay API](https://developer.samsung.com/smarttv/develop/api-references/samsung-product-api-references/avplay-api.html).
- **Mínimo comprobado en TV real: ninguno**. No se ha aportado modelo, firmware, acceso a TV ni certificado. No hay mediciones físicas de primera imagen, fluidez o consumo.
- **Objetivo recomendado provisional: Tizen 4.0 o superior**, por el motor Chromium M56 y una base multimedia más amplia. Es una decisión de proyecto pendiente de validación; la experiencia completa depende además del modelo y del contenido. Mantener una variante conservadora para 2.3/2.4/3.0 permite investigar cobertura antigua sin imponerle efectos pesados. [Motores web](https://developer.samsung.com/smarttv/develop/specifications/web-engine-specifications.html).

## Prueba local en emulador, separada de TV física

El 5 de noviembre se observó vídeo visible en seis sesiones HLS de **0.3.0** con cinco canales distintos. Se hicieron cinco cambios con el control Siguiente y las teclas equivalentes a Canal+ y Canal−. La actualización firmada a **0.3.1** se instaló y reprodujo cinco canales adicionales desde Todo, incluidos deportes, música y cine. Todo mostró 96 canales, Nacionales mostró 9 y fue posible volver al total. La comprobación visual cubre el arranque y el avance en las muestras. La medición de pausas breves, audio y la prueba física siguen pendientes. [Registro 0.3.0](../../tv-client/artifacts/tizen-0.3.0-live-zap.json), [registro 0.3.1](../../tv-client/artifacts/tizen-0.3.1-live-zap.json), [teclas equivalentes](https://developer.samsung.com/smarttv/develop/guides/user-interaction/keyboardime.html).

El 4 de noviembre de 2026 se arrancó la VM existente **T-samsung-10.0-x86_64**, imagen Samsung TV 10.0.6, 1920×1080, cuatro vCPU y 1024 MiB. `sdb capability` confirma plataforma **Tizen 10.0**, arquitectura x86_64 y perfil Samsung TV. Se instaló y abrió con éxito el WGT de la versión anterior; después se habilitó Web Inspector. Su endpoint de versión devolvió **Chromium 130.0.6723.116**. Son pruebas de instalación, lanzamiento y disponibilidad de inspección; no equivalen a reproducción, latencia, liberación XUI ni compatibilidad antigua. No se introdujeron cuentas IPTV para esas operaciones.

Posteriormente se registraron por CDP login, ficha VOD y foco de catálogo con flechas como correctos en ese emulador. Tres muestras entraron en `AVPlay PLAYING` y avanzaron su reloj: HLS, TS directo y VOD. El evento nativo de tiempo apareció a **5637 ms, 582 ms y 861 ms**, respectivamente. **No se demostró fotograma decodificado visible**, audio audible, latencia de programación ni aislamiento/liberación de conexiones XUI; el informe mantiene `visibleDecodedFrameProven: false`. No convertir esos tiempos en «primera imagen» ni las conexiones globales del proveedor en una medición de esta sesión. Evidencia local: `tv-client/artifacts/tizen-emulator-results.json`.

Los paquetes finales 0.1.0 se reconstruyeron después de ajustes de interfaz, favoritos, pausa y límites de seek. Su hash de fuente es `e1dfe5daf3f4202e24b4296a206714f4f135e3d99ef39c0c8849e01de07a1be5`; pasaron 53 pruebas unitarias y verificación de copias/firma. El WGT final **sí se instaló y ejecutó** mediante SDK sobre el mismo app ID/versión del emulador, y se observó por CUA su pantalla inicial de login sin introducir credenciales. Esto comprueba reemplazo de desarrollo de la misma versión, no actualización a una versión superior ni conservación del almacenamiento.

Las pruebas CDP de medios anteriores pertenecen al hash de fuente `c4dba314e600872406fd42693e71367f583d8825de48e805b3185c75c8e3ac41`. **No se repitieron medios en el binario final**: conservar esta distinción en cualquier recomendación de compatibilidad. El rechazo automático de un intento intermedio de depuración no se eludió; la última instalación y apertura se realizaron con comandos SDK simples ya autorizados, sin reintentar ese depurador.

La única VM Samsung TV configurada era 10.0. La existencia de carpetas SDK 2.x–9.x no demuestra que existan imágenes TV antiguas arrancables. No se probaron Tizen 2.3/2.4/3.0 ni una TV física. El emulador documenta diferencias de hardware, foco de ratón y funciones como UHD/long-press; el simulador Samsung es distinto y algunas APIs/protocolos devuelven datos/vídeos simulados. [Emulator Limitations](https://developer.samsung.com/smarttv/develop/getting-started/using-sdk/tv-emulator/emulator-limitations.html), [TV Simulator](https://developer.samsung.com/smarttv/develop/getting-started/using-sdk/tv-simulator.html).

## Matriz de plataforma

Las referencias son familias/grupos oficiales, no todos los modelos de un año. Hay que registrar código completo, región y firmware. Las funciones indicadas son objetivos técnicamente implementables, no resultados físicos.

| Plataforma | Versión del sistema | Modelos/años de referencia | Arquitectura utilizada/propuesta | Funciones disponibles documentalmente u objetivo | Limitaciones | Evidencia documental | Prueba física realizada |
|---|---|---|---|---|---|---|---|
| Samsung Tizen TV | 2.3 | 2015; 15TV_STANDARD2, p. ej. UJ5500; 15TV_STANDARD1, p. ej. UJU6400 | Web ES5 conservadora + AVPlay; WGT | Interfaz, mando y reproducción de formatos admitidos; objetivo de catálogo con DOM limitado | Suelo experimental; HLS básico; no prometer pistas múltiples, HEVC Main10 o UHD por el año | [Grupos](https://developer.samsung.com/smarttv/develop/specifications/tv-model-groups.html), [AVPlay](https://developer.samsung.com/smarttv/develop/api-references/samsung-product-api-references/avplay-api.html), [vídeo 2015](https://developer.samsung.com/smarttv/develop/specifications/media-specifications/2015-tv-video-specifications.html) | No |
| Samsung Tizen TV | 2.4 | 2016; 16TV_STANDARD1/2; también 17TV_ENTRY_CN1 en 2017 | Mismo núcleo ES5 + AVPlay, perfil reducido | Mismo objetivo funcional; HLS según etiquetas admitidas | WebKit; Fetch ausente; todavía sin HLS fMP4; comprobar pistas por protocolo | [Motor](https://developer.samsung.com/smarttv/develop/specifications/web-engine-specifications.html), [HLS](https://developer.samsung.com/smarttv/develop/specifications/general-specifications.html), [grupos](https://developer.samsung.com/smarttv/develop/specifications/tv-model-groups.html) | No |
| Samsung Tizen TV | 3.0 | 2017; 17TV_PREMIUM/STANDARD | Núcleo compartido + AVPlay; perfil conservador por defecto | HLS fMP4 y pistas múltiples donde el protocolo lo admita | Chromium M47 antiguo; no asumir APIs web modernas | [Motor](https://developer.samsung.com/smarttv/develop/specifications/web-engine-specifications.html), [streaming](https://developer.samsung.com/smarttv/develop/specifications/general-specifications.html) | No |
| Samsung Tizen TV | 4.0–5.5 | Referencia 2018–2020, grupos oficiales específicos | Núcleo compartido + AVPlay; perfil visual según capacidad | Objetivo completo de NEXO sujeto al contenido | Recomendación provisional; codecs/audio cambian por grupo; medir memoria mientras reproduce | [Motor](https://developer.samsung.com/smarttv/develop/specifications/web-engine-specifications.html), [especificaciones por año](https://developer.samsung.com/smarttv/develop/specifications/media-specifications.html) | No |
| Samsung Tizen TV | 6.0–10.0 | Referencia 2021–2026; registrar firmware efectivo | Núcleo web compartido + AVPlay; Flutter nativo es alternativa desde 6.0 | Objetivo completo; LL-HLS sólo donde lo documenten las etiquetas y el origen | No presuponer formato moderno universal; firmware puede actualizar plataforma en líneas recientes | [Flutter](https://developer.samsung.com/smarttv/develop/native/flutter.html), [plataforma](https://developer.samsung.com/smarttv/develop/specifications/general-specifications.html) | No |
| Samsung Legacy Platform (frecuentemente llamado Orsay) | TV SDK 5.1 / anteriores | 2010–2014 y **15TV_ENTRY en 2015**, p. ej. UJ5200/UJ6203 según grupo | Desarrollo/adaptador y paquete Legacy separados; no WGT Tizen | Por investigar con SDK/API Legacy y equipo exacto | No ejecuta esta ruta Tizen. Nuevas presentaciones Legacy a tienda ya no se admiten | [Grupos](https://developer.samsung.com/smarttv/develop/specifications/tv-model-groups.html), [Legacy](https://developer.samsung.com/smarttv/legacy/overview.html), [registro Q13](https://developer.samsung.com/tv-seller-office/faq/application-registration.html) | No |

**Excepción esencial:** la tabla oficial de grupos distingue Tizen y Samsung Legacy Platform incluso dentro de 2015. También incluye grupos 2017 con Tizen 2.4. El año y el User-Agent por sí solos no son una matriz de compatibilidad. [TV Model Groups](https://developer.samsung.com/smarttv/develop/specifications/tv-model-groups.html).

## Comprobaciones separadas

### Interfaz y mando

Samsung documenta WebKit r152340 para Tizen 2.3/2.4; Chromium M47 para 3.0, M56 para 4.0, M63 para 5.0, M69 para 5.5 y M76 para 6.0. Fetch no está disponible en 2.3/2.4. La ruta antigua debe evitar dependencias obligatorias de módulos, sintaxis moderna o renderizadores WebAssembly; ES5 y XMLHttpRequest reducen ese bloqueo. Es una elección de compatibilidad, no una medida de fluidez. [Web Engine Specifications](https://developer.samsung.com/smarttv/develop/specifications/web-engine-specifications.html).

Las flechas, Enter y Back se detectan sin registro. Para teclas multimedia se deben registrar las disponibles; el registro por lotes está documentado desde modelos 2016, así que 2015 necesita registro individual. Back usa 10009. [Remote Control](https://developer.samsung.com/smarttv/develop/guides/user-interaction/remote-control.html).

La interfaz de NEXO conserva el negro/celeste, geometría de tarjetas y foco por borde siempre visibles; perfil antiguo sin desenfoque, transparencias, animaciones de desplazamiento ni sombras múltiples. Virtualizar filas/tarjetas y limitar imágenes vivas. Activar mejoras sólo tras detectar capacidades; reducir efectos si aumenta el retraso del mando. Ningún umbral de RAM/FPS está validado todavía.

### API de reproducción

AVPlay existe desde 2.3 y se carga con `$WEBAPIS/webapis/webapis.js`. Ofrece open, prepareAsync, play, pause, stop, close, seekTo, callbacks y pistas. Tiene estados estrictos; seleccionar audio requiere PLAYING (READY sólo para Smooth Streaming), mientras TEXT también admite PAUSED. AUDIO en DASH se documenta desde Tizen 5.0; TEXT no se admite mediante setSelectTrack en DASH. `suspend`/`restore` pueden fallar por capacidad/estado. [AVPlay API](https://developer.samsung.com/smarttv/develop/api-references/samsung-product-api-references/avplay-api.html).

El adaptador debe serializar stop/close/open y usar identificador de sesión para descartar callbacks sustituidos. Esto impide que la aplicación arranque una sesión vieja; **no demuestra** la liberación instantánea del socket del firmware o del proveedor. Medir conexiones XUI por separado, incluyendo cambios rápidos y Kill administrativo. Un callback genérico de error no demuestra un corte administrativo.

### Protocolos y latencia

El soporte documentado distingue HLS v3 en 2.3; `EXT-X-MEDIA`, BYTERANGE e I-FRAMES desde 2.4; `EXT-X-MAP`/HLS fMP4 desde 3.0. Varias etiquetas LL-HLS aparecen desde 6.0 y PRELOAD_HINT desde 7.0. El suelo conservador es **HLS MPEG-TS + AVC/AAC**, verificado contra el manifest real. No imponer CMAF ni LL-HLS a la variante antigua. [General Specifications, tablas de streaming/HLS](https://developer.samsung.com/smarttv/develop/specifications/general-specifications.html).

No confundir TS como contenedor admitido con cualquier URL de TS directo ilimitado. Probar TS HTTP real con los encabezados, redirecciones y comportamiento del proveedor. Samsung descarta UDP para estos televisores de consumo; no trasladar capacidades de Hotel TV. Seek en HLS depende de los segmentos conservados por el origen. [Multimedia Streaming Q&A](https://developer.samsung.com/smarttv/develop/faq/multimedia-streaming.html).

Abrir en dos segundos no garantiza estar a menos de 25 segundos del directo. Registrar primera imagen y comparar tiempo de emisión con reloj/origen por separado. Remux puede resolver contenedor/segmentación sin recodificar; transcodificar sí consume cómputo y puede reducir calidad. No se ha introducido infraestructura de ese tipo.

### Vídeo y contenedores

Las tablas de 2015 ya separan 15TV_PREMIUM, STANDARD1 UHD y STANDARD2 FHD. Para STANDARD2 figuran MP4/MKV/TS y H.264 BP/MP/HP hasta FHD; HEVC figura Main, mientras los grupos UHD tienen perfiles diferentes. H.264 FHD se limita a nivel 4.1, sin FMO/ASO/RS. El índice corrupto puede impedir seek y superar bitrate/fps puede atascar reproducción. La tabla no valida todos los archivos con esa extensión. [2015 TV Video Specifications](https://developer.samsung.com/smarttv/develop/specifications/media-specifications/2015-tv-video-specifications.html).

Para 2016 en adelante, comprobar el grupo específico en la [página de especificaciones multimedia](https://developer.samsung.com/smarttv/develop/specifications/media-specifications.html) y la tabla de vídeo del año. No usar HEVC, VP9, HDR o 4K como requisitos de la UI.

### Audio

En 2015 se documentan AAC/HE-AAC, AC-3/DD+, MP3 y otras variantes con restricciones de perfil/canales/contenedor. Esto no convierte DTS, audio multicanal ni passthrough en requisitos universales. Usar AAC estéreo como candidato conservador, probar idioma/selección activa y desincronización por separado. [Especificaciones de audio 2015](https://developer.samsung.com/smarttv/develop/specifications/media-specifications/2015-tv-video-specifications.html).

### Subtítulos

AVPlay dispone de subtítulos internos y externos. La guía exige rutas locales absolutas para archivos externos; recomienda descargar en almacenamiento privado temporal y configurar en IDLE antes de prepare. El enumerado de pistas devuelve index y extra_info, que debe analizarse con tolerancia a datos incompletos. La API permite desactivar la presentación mediante silent subtitle; no asumir que una URL SRT remota funciona directamente. [Subtitles](https://developer.samsung.com/smarttv/develop/guides/multimedia/subtitles.html).

El formato y el transporte importan: probar SRT, WebVTT HLS y texto incrustado disponibles en el proveedor por separado; no prometer ASS/SSA/PGS universal. No confundir títulos vacíos o índices con idioma conocido. El cliente conserva presentación nativa: `setSilentSubtitle(false)` muestra subtítulos y la referencia dice que la app no recibe eventos de subtítulos en ese modo. No se añade una segunda capa HTML que pueda duplicarlos. [AVPlay API](https://developer.samsung.com/smarttv/develop/api-references/samsung-product-api-references/avplay-api.html).

### Almacenamiento y red

La documentación limita Web Storage a **5 MB por aplicación**; para más datos señala filesystem. Mantener historial/preferencias acotados, capturar cuota agotada y usar memoria como respaldo; no persistir imágenes ni catálogos completos en localStorage. [Using Web Storage](https://developer.samsung.com/smarttv/develop/guides/data-handling/using-web-storage.html).

La política de instalación elimina los datos al desinstalar, por lo que actualización y reinstalación deben probarse como casos diferentes. WGT no se instala copiándolo por USB; existe un flujo de demostración TMG/licencia en Seller Office, sujeto a su acceso. [Application Installation Q&A](https://developer.samsung.com/smarttv/develop/faq/application-installation.html).

CSP/permisos no sustituyen CORS ni garantizan confianza en el certificado del proveedor. Registrar en cada firmware HTTP/HTTPS, cadena TLS, redirección, caducidad y CORS. No registrar URLs con usuario/contraseña ni desactivar validación TLS como solución.

## Alternativas y distribución

**Flutter nativo Tizen:** Samsung lo admite comercialmente desde **Tizen 6.0**. Por tanto excluye documentalmente 2.3–5.5 para esta vía aunque Flutter genérico o proyectos comunitarios admitan otros perfiles. En productos 2026 Samsung exige SDK/librerías compatibles con su toolchain actualizada. Es alternativa para modelos nuevos, con coste de mantener otra UI/adaptadores; no debe ser la única vía si la prioridad es llegar a 2015. [Flutter for Tizen](https://developer.samsung.com/smarttv/develop/native/flutter.html).

**Flutter Web:** no hereda ese soporte nativo ni garantiza AVPlay, mando o decodificadores. Su viabilidad depende del renderer y del runtime generado por la versión real del proyecto. Comparar el bundle antes de fijar mínimo; para generaciones WebKit el cliente DOM conservador evita una dependencia de renderizador moderno. Esta es una inferencia arquitectónica, no una declaración de Samsung sobre Flutter Web.

**Paquete Tizen:** `required_version="2.3"` conserva el suelo del manifiesto, sin convertir APIs posteriores en compatibles. Samsung permite importar usando perfil SDK más reciente sin modificar ese atributo. [Importing Web Applications](https://developer.samsung.com/smarttv/develop/getting-started/creating-tv-applications/importing-tv-applications.html).

Las extensiones TV 1.0/2.0 correspondientes a 2.3/2.4 se retiraron por problemas de seguridad. El SDK actual puede advertir sobre la plataforma antigua; la FAQ dice que el aviso no afecta por sí mismo al funcionamiento en TVs anteriores. Se requiere probar instalación real con firmware/certificado actuales; la ausencia del antiguo emulador no excluye automáticamente el TV. [Archive](https://developer.samsung.com/smarttv/develop/tools/tv-extension/archive.html), [Tizen Studio Q&A](https://developer.samsung.com/smarttv/develop/faq/tizen-studio.html).

Todos los paquetes necesitan firma válida: cuenta Samsung Developer, certificado de autor y distribuidor con DUID del TV de prueba. Conservar el mismo autor para actualizar. No renombrar un ZIP sin firmar como si fuese un WGT instalable. [Creating Certificates](https://developer.samsung.com/smarttv/develop/getting-started/setting-up-sdk/creating-certificates.html).

**Legacy/Orsay:** requiere player/API Legacy, manifiesto y empaquetado propios. Se podría reutilizar parte del DOM ES5, contratos y tokens visuales, pero hay que implementar y probar el adaptador específico. Samsung conserva documentación/SDK Legacy para desarrollo y pruebas antiguas. [Samsung Legacy Platform](https://developer.samsung.com/smarttv/legacy/overview.html). Sin embargo, la FAQ vigente de Seller Office **excluye nuevas presentaciones de aplicaciones Samsung Legacy Platform**: sólo se presenta la versión Tizen. Es un bloqueo concreto de distribución, aunque un equipo antiguo aún permita pruebas locales. Si el TV no permite instalación/desarrollo o el formato queda fuera, ofrecer versión Legacy restringida sólo con flujo local verificado, o dispositivo externo HDMI compatible. [Application Registration Q&A, Q13](https://developer.samsung.com/tv-seller-office/faq/application-registration.html).

## Teclado nativo de Samsung

En una prueba anterior con Tizen 10, devolver el foco al campo al cerrar el teclado anterior también abría el IME nativo. Las versiones anteriores deshabilitaban el IME con `use.ime=false`. En 0.3.3 se retiran esa restricción y el teclado de la app. Samsung habilita el IME por defecto y documenta su apertura con OK, clic o foco en un campo editable. Los eventos Done y Cancel identifican el cierre del editor. [Teclado/IME de Samsung](https://developer.samsung.com/smarttv/develop/guides/user-interaction/keyboardime.html).

Durante la edición, la aplicación ajusta el área visible del formulario. Las pruebas de navegador con eventos de IME simulados comprueban la lógica de foco y edición. Samsung documenta problemas de visualización del IME en el emulador. La comprobación del teclado, el foco y el área visible sigue pendiente por firmware físico. [Diseño de entrada](https://developer.samsung.com/smarttv/design/text-input.html), [FAQ del emulador y del IME](https://developer.samsung.com/smarttv/develop/faq/user-interaction.html).

En Tizen 10 Emulator se instaló el WGT 0.3.3. Con el mando virtual se llegó al campo Contraseña y se abrió el teclado QWERTY nativo con OK. El carácter ingresado apareció enmascarado y el campo quedó por encima del teclado. Done cerró el teclado, restauró la distribución normal y devolvió el foco al campo. [Informe de verificación 0.3.3](../../tv-client/packages/package-verification.json).

## Evidencia pendiente para aceptar un modelo

Registrar: modelo completo/región/firmware/Tizen real, paquete y hash, firma, tipo de prueba (PC/emulador/TV), URLs redactadas, protocolo/container/codecs/perfiles/audio/subtítulos. Para cada caso: instalación/actualización, login, foco tras 50 idas y vueltas de catálogo, 50 cambios de canal, 2 h de directo y VOD, pausa, subtítulos/audio, red perdida/restaurada, suspensión y cierre/cambio de cuenta. Medir primera imagen, cambio, liberación, latencia y crecimiento de memoria/almacenamiento, con navegación mientras reproduce. Los números son **criterios propuestos**, no resultados obtenidos.

La preparación para tienda queda pendiente de pruebas físicas, permisos/credenciales de desarrollador, grupos disponibles en Seller Office y requisitos de contenido/distribución. Un WGT compilado o una página fluida en PC no satisface estos criterios.
