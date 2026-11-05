# NEXO TV: protocolo de validación y evidencia

Las mediciones citadas de versiones 0.3.x se hicieron antes del cambio de marca. El paquete de NEXO requiere su propio registro de validación.

Fecha de preparación: **2026-11-04**, zona horaria de registros humanos `America/Guayaquil` (UTC−05:00).

## Estado y alcance

**No se ha probado ningún televisor físico.** La matriz `PHYSICAL_TEST_MATRIX.csv` contiene 52 casos de planificación por generación y formato; todas sus mediciones están vacías y sus resultados figuran como `NO_EJECUTADO`. Los años y nombres de plataforma son referencias para localizar equipos. No representan todos los modelos de esos años, ni afirman que una variante Legacy esté implementada.

Separar cuatro clases de evidencia:

| Entorno | Qué puede demostrar | Qué queda fuera |
| --- | --- | --- |
| Node con dobles de APIs | Contratos, cancelación, callbacks, presupuestos de datos y estado | Decodificación, GPU, red del TV, instalación y conexiones XUI reales |
| Navegador PC | Flujos de UI, teclado, geometría y foco en ese navegador | Motor antiguo real, mando físico, AVPlay, pipeline LG |
| Emulador/simulador | Integración de APIs que implemente y empaquetado de ese entorno | Rendimiento, capacidades multimedia y comportamiento del firmware físico |
| TV física | Ese modelo/región/firmware con esos formatos y origen | Otros modelos, firmwares, formatos o proveedores no ensayados |

La **versión mínima comprobada** sólo cambia al completar los casos críticos en un modelo real identificado. La mínima documental y la recomendada siguen siendo conceptos distintos. Las fuentes y límites por plataforma están en `LG_EVIDENCE.md` y `SAMSUNG_EVIDENCE.md`.

## Comprobaciones automatizadas

Desde `tv-client` ejecutar `npm test`. Para aislar servicios y clasificación: `node --test test/services.test.cjs test/runtime.test.cjs`.

Los tests de estos dos archivos verifican autorización/caducidad; conservación exacta y codificación de contraseña; rechazo de esquemas y userinfo en servidor; concurrencia máxima de dos XHR; deduplicación y cancelación por consumidor; invalidación de callbacks de otra cuenta, incluidos hits de caché diferidos; caché acotada y caducidad; rechazo de respuesta/catálogo excesivos; separación de preferencias por cuenta; límites de favoritos/historial; marcador exacto sin restar nueve segundos y reinicio al completar; cuotas de almacenamiento fallidas; versiones desconocidas conservadoras; refinamiento LG una sola vez y tolerancia a teclas opcionales no registrables.

Se usan credenciales ficticias, reloj controlado, XHR y almacenamiento en memoria. Un test verde no convierte un dispositivo en compatible. El reporte de ejecución debe guardar comando, fecha, versión de Node, número real de pruebas y resultado; no copiar un número estático de este documento.

Las URLs de reproducción y credenciales no se guardan en preferencias. Se descarta también la URL de cartel al persistir, porque eliminar sólo la query **no elimina tokens o credenciales dentro del path**. El catálogo vivo puede conservar imágenes en memoria; evaluar igualmente proveedores que incluyan secretos en títulos o identificadores, sin registrar sus respuestas completas.

## Preparación de cada equipo

1. Registrar código de modelo completo, región, firmware, versión de sistema/API leída del equipo, tipo de mando y resolución efectiva. Guardar captura del panel de información. No confundir versión de firmware con webOS/Tizen.
2. Registrar ID/versión de app, hash SHA-256 del paquete, perfil de efectos seleccionado, herramientas y certificado utilizado. No incluir claves privadas ni contraseñas. Comprobar que la firma y el permiso de instalación corresponden a ese dispositivo.
3. Usar cuenta de pruebas con límite de conexiones conocido y acceso autorizado a observar/controlar sus sesiones XUI. Anotar conexión Ethernet/Wi-Fi, banda y estado de red. Asegurar reloj sincronizado si se mide latencia.
4. Inventariar cada muestra: directo/VOD, protocolo, contenedor, manifest HLS real, códec/perfil/nivel, fps/resolución/bitrate, audio/canales/idiomas y subtítulos. Conservar un ID saneado de la muestra. La extensión `.m3u8`/`.ts`/`.mkv` no es el inventario.
5. Probar autenticación API, imágenes, manifest, segmentos y VOD por separado: HTTPS/cadena de confianza, redirecciones, permisos/CSP/CORS. Registrar dónde falla sin copiar URLs con usuario/contraseña/token.

El ZIP de pruebas para NetCast 4.0–4.5 tiene su propio manifiesto y ruta de instalación. Mantener los casos físicos como `NO_EJECUTADO` hasta probarlos en el equipo. Samsung Legacy requiere un desarrollo y una ruta de instalación propios. [Validación del candidato NetCast](NETCAST.md)

## Secuencia física por modelo y formato

| Fase | Procedimiento | Evidencia necesaria |
| --- | --- | --- |
| Instalación y actualización | Instalación limpia; arranque en frío; login; cerrar/reabrir; instalar versión siguiente con mismo ID; repetir login/preferencias | Paquetes/hashes, pasos y resultado; persistencia real observada; sin atribuir permanencia a Developer Mode |
| Cuenta | Contraseña con espacios y símbolos; cuenta caducada/deshabilitada; cambio de cuenta mientras carga catálogo | Mensaje correcto, sin contenido/peticiones tardías de otra cuenta ni credenciales en registros |
| UI y mando | Inicio, directo, películas, series, búsqueda, lista, historial y perfil. Fichas, temporadas, diálogos y regreso a la cabecera o tarjeta anterior. Abrir el teclado nativo en conexión, búsqueda y perfil. | Vídeo del mando y pantalla. El campo activo queda visible, la edición responde y al cerrar el teclado se puede continuar navegando. Registrar también la recuperación de foco, desplazamiento y posición. |
| Entrada física | Flechas/OK/Atrás y teclas multimedia presentes; LG Magic Remote con puntero y direccional; Samsung Smart Remote/tradicional según equipo | Anotar mando exacto y teclas realmente recibidas; no marcar como fallida una tecla ausente del hardware |
| Arranque de vídeo | Abrir cada muestra cinco veces; medir desde OK hasta primera imagen visible con movimiento | Valores individuales, mediana y p95; error si hubo imagen negra/audio solo |
| Cambio de canal | 100 cambios alternando intervalos de 150–300 ms y cambios pausados; continuar navegando | Vídeo, tiempos, una sesión lógica final correcta, ausencia de callbacks que restauren canal anterior |
| Cierre de conexión | Salir del player, cambiar contenido/cuenta y cerrar app; observar servidor | Hora del cierre, conexiones XUI antes/después y retardo hasta liberación; el estado interno del cliente no basta |
| Kill XUI | Con reproducción estable, ejecutar corte administrativo autorizado sobre esa cuenta de prueba; observar al menos 60 s | Acción/hora de servidor, señal/error que recibe la plataforma, conexiones; ninguna recuperación que anule el corte sin acción explícita del usuario |
| Pérdida de red | Desconectar 30 s y 2 min; restaurar; repetir fallo de proveedor/401/403 | Número y tiempos de reintentos; recuperación acotada; nada de bucles de reconexión |
| VOD y marcador | Reproducir hasta marcador conocido; salir/reabrir; seek; pausar 10 min/reanudar; completar contenido | Valor guardado y primer tiempo observado; no aplicar retroceso fijo de nueve segundos; distinguir ajuste del decoder al keyframe |
| Pistas | Enumerar idiomas, seleccionar cada audio/subtítulo; desactivar texto; volver; repetir en episodio siguiente | Sólo una pista de cada tipo seleccionada; comprobar audio escuchado/texto visible, no sólo etiqueta del menú |
| Ciclo de vida | Cambiar a otra app, Home, suspensión y reactivación; repetir diez veces | No audio oculto/sesión abandonada; comportamiento de reanudación anotado; no asumir soporte de suspend/restore |
| Duración | Directo al menos 2 h; VOD de duración completa; anotar pausas, congelaciones y errores | Tiempo total real, incidencias y recuperación; no usar temporizador simulado |
| Uso repetido y controles bajo vídeo | Repetir 200 aperturas/regresos de fichas y desplazamientos de catálogo alternando catálogo/player; después medir controles del player con vídeo activo. El player es de pantalla completa: el catálogo no navega simultáneamente sobre el vídeo. Medir tras estabilización | Memoria, DOM/imágenes vivas, almacenamiento y retardo del mando al inicio y final; sin tendencia de crecimiento continuo ni degradación observable |

Estas cantidades son el **plan de ensayo**, no ejecuciones realizadas. Si una prueba falla o el formato carece de capacidad documental, registrar el bloqueo concreto, la señal observada y su alternativa. No introducir remux/transcodificación ni servicios adicionales como resultado implícito de un fallo.

## Definiciones de las mediciones

- `first_frame_ms`: OK/apertura hasta primera imagen real. `loadedmetadata`, `canplay` o `prepareAsync` por sí solos no demuestran una imagen visible; indicar método de observación (cámara, herramienta del equipo o evento validado contra imagen).
- `channel_change_ms`: orden de cambio hasta imagen del **canal solicitado final**. Conservar distribución de los 100 cambios en reporte adjunto.
- `release_ms`: orden de cierre hasta desaparición de la conexión observada en XUI; registrar además la resolución y demora del propio panel/log del servidor. No deducir cero milisegundos de un `close()` retornado.
- `live_delay_s`: diferencia entre señal emitida de referencia con hora conocida e imagen del TV, corrigiendo desfase de relojes. Si el origen no permite establecer emisión real, escribir `NO_MEDIBLE` en nota y dejar la celda vacía. Objetivo del usuario: máximo 25 s donde el origen lo permita.
- `remote_p95_ms`: p95 de al menos 100 pulsaciones hasta el cambio visual de foco, medido bajo reproducción y después de navegación repetida. Mantener las muestras; documentar método/precisión. Comparar perfil reducido/estándar en el mismo dispositivo.
- `memory_*`: herramienta y unidad, incluyendo memoria nativa/media si es observable. El heap JS no equivale a memoria total del proceso. Si no es observable, celdas vacías y limitación explícita.
- `storage_*`: bytes observados para datos de app con el mismo método antes/después. Diferenciar datos del cliente, caché del motor y almacenamiento temporal del decoder cuando sea posible.

No se han impuesto tiempos de arranque, CPU o memoria como garantías sin medir el hardware. El criterio funcional exige reproducción continua, foco/mando utilizable mientras reproduce, ausencia de crecimiento sostenido tras estabilizar y cierre comprobado; acordar umbrales por dispositivo usando las mediciones iniciales. Desactivar efectos costosos conserva el diseño negro/celeste y la geometría/foco; no justifica eliminar fichas o controles necesarios.

## Cómo completar la matriz

La muestra del 5 de noviembre de 2026 comparó el reloj incrustado en RTS durante *La Noticia en la Comunidad* con el reloj del PC en Guayaquil. Se hicieron tres lecturas por formato y emulador con la versión 0.3.1. Las medianas fueron 39,7 s por HLS y 15,7 s por MPEG-TS en LG webOS TV 26 Simulator con el puente local, y 45,5 s por HLS y 26,9 s por MPEG-TS en Samsung Tizen 10 Emulator con AVPlay. Los valores incluyen el transporte y la reproducción. [Muestras y método](../../tv-client/artifacts/rts-live-delay-2026-11-05.json), [parrilla oficial RTS](https://www.rts.com.ec/programacion/), [señal oficial RTS](https://www.rts.com.ec/envivo/).

Duplicar una fila para cada modelo real, versión de firmware y fuente ensayada; no reemplazar una generación por una declaración universal. Mantener `system_version_target` como referencia y completar `observed_sdk_version`. El campo `test_suite` requiere un reporte adjunto con resultado individual de cada fase anterior. La fila completa sólo puede pasar cuando todas las fases aplicables han pasado.

Estados permitidos: `NO_EJECUTADO`, `EN_CURSO`, `PASS`, `FAIL`, `BLOQUEADO`. `PASS` necesita `exact_model`, `firmware`, `observed_sdk_version`, fecha/zona y `evidence_file`. Para una fase no aplicable, explicar el motivo en el reporte; no usarlo para ocultar una función requerida pendiente. En `notes` explicar formatos incompatibles y limitaciones concretas.

Guardar evidencias saneadas en una carpeta por ejecución, por ejemplo `docs/tv/evidence/2026-11-04/modelo-firmware/`: inventario, resultados por fase, muestras de tiempos, capturas y hashes. **No hay resultados físicos en esa ruta como parte de esta entrega.** No exportar credenciales, URLs de streaming, respuestas de autenticación completas, certificados privados ni tokens; preferir IDs de muestra y errores/counters permitidos.

## Salida hacia tiendas

Preparar revisión de tienda después de validar firma/ID/assets/permisos, política de privacidad, derechos de contenido, reproducción y mando en cada grupo declarado. Presentar la matriz real y sus restricciones. Los casos antiguos con instalación/certificado pendiente quedan fuera de una declaración de soporte hasta resolverlos. Un paquete construido y una cuenta de desarrollador no equivalen a aceptación de la tienda.
