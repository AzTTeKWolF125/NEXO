# NEXO: referencia de interfaz Android TV

Las capturas históricas de referencia se tomaron antes del cambio de marca. Las instrucciones de comparación siguen disponibles para generar referencias con NEXO.

Auditoría del **4 de noviembre de 2026**. Esta referencia procede de las rutas y widgets de producción de este proyecto. Las imágenes se renderizaron con Flutter en Windows, fixtures sintéticos y `TargetPlatform.android`; **no son fotografías de un televisor físico ni evidencia de reproducción de vídeo**. La tabla de diferencias conserva el diagnóstico de la versión web anterior; la sección final identifica los ajustes comprobados y el alcance de esa comprobación.

## Ruta activa: la referencia correcta

[`main.dart`](../../lib/main.dart) decide en su builder raíz: con cuenta activa, si no es escritorio y `DeviceMode.isTv(context)` devuelve true, muestra **`HomeScreen`**. `DashboardScreen` corresponde al otro flujo y **no es la referencia visual de Android TV**. La selección de cuenta también envía a `HomeScreen` en modo TV.

`HomeScreen → _HomeContent.build → _buildTvDashboard` construye una fila con rail lateral y contenido. `_push` envuelve `LiveTab`, `VodTab`, `SeriesTab` y Ajustes en `_TvSectionShell`, con el rail compacto. Las fichas se abren posteriormente como rutas propias a pantalla completa; el player también es pantalla completa.

| Pantalla/componente | Fuente de producción | Rasgo que debe conservar el cliente TV |
| --- | --- | --- |
| Selección del flujo | [`main.dart`](../../lib/main.dart), builder alrededor de línea 479; [`account_selection_screen.dart`](../../lib/screens/account_selection_screen.dart) | Android TV usa HomeScreen; no copiar DesktopDashboard ni el dashboard móvil. |
| Inicio TV | [`home_screen.dart`](../../lib/screens/home_screen.dart), `_buildTvDashboard` alrededor de línea 680 | Rail, saludo/perfil arriba, **tres** tarjetas de navegación, dos minitarjetas y filas Continuar viendo/Mi lista. |
| Rail y contenedor | Mismo archivo: `_TvSideRail` 1181, `_TvSectionShell` 1300, `_TvRailButton` 1370 | Rail ancho en Inicio, compacto en catálogos. No menú horizontal global. |
| Cabecera y accesos Inicio | Mismo archivo: `_TvHeader` 1445, `_TvMiniTile` 1494, `_TvSectionTitle` 1552 | Avatar/estado de cuenta, última actualización, liberar caché, Ajustes y filas plegables con contador. |
| Tarjetas de acceso | [`tv_focus_card.dart`](../../lib/widgets/tv_focus_card.dart), `TvCatalogNavigationCard` | Tarjetas bajas y anchas, icono en caja 36, refrescar y flecha superior, título y conteo abajo. |
| Películas/series | [`vod_tab.dart`](../../lib/screens/vod_tab.dart), build 388; [`series_tab.dart`](../../lib/screens/series_tab.dart), build 356 | AppBar, búsqueda local, chips con contadores, encabezado de resultados y rejilla de pósteres. |
| Directo | [`live_tab.dart`](../../lib/screens/live_tab.dart), build 670 | Título “TV en Vivo”, ordenar/EPG/actualizar, buscar canales, categorías y rejilla más densa con LIVE. |
| Búsqueda/chips/tarjetas | [`common.dart`](../../lib/widgets/common.dart): `SearchBar2` 916, `CategoryChip` 1132, `CategoryBar` 1291, `ContentCard` 1373, `ContentGrid` 1867 | Tamaños, recorte de imagen, metadatos, rating, progreso, favoritos y foco específicos por componente. |
| Ficha VOD | [`vod_detail_screen.dart`](../../lib/screens/vod_detail_screen.dart), build 298; `ContentDetailToolbar`/`ContentDetailHero` en common.dart 197/276 | Toolbar NEXO, héroe con póster a la izquierda, metadatos, caja de acciones y Sinopsis debajo; sin rail. |
| Ficha de serie | [`series_detail_screen.dart`](../../lib/screens/series_detail_screen.dart), build 797 | Mismo héroe; reproducir temporada, Mi lista, selector de temporada y episodios agrupados debajo. |
| Player | [`player_screen.dart`](../../lib/screens/player_screen.dart) autoriza y delega a [`player_screen_native.dart`](../../lib/screens/player_screen_native.dart), build 3117 | Vídeo nativo IJK en Android con controles Flutter propios; no confundir con otra UI nativa de ExoPlayer. |
| Acceso/perfil | [`login_screen.dart`](../../lib/screens/login_screen.dart), build 500 y `_LoginBrandPanel` 1810; [`account_profile.dart`](../../lib/widgets/account_profile.dart), [`account_editor.dart`](../../lib/widgets/account_editor.dart) | Marca a la izquierda/formulario a la derecha; avatar/edición de perfil reales, no una cabecera web genérica. |

Los números son referencias del estado auditado; los nombres de clase permiten localizar el componente si cambia la numeración.

## Referencias renderizadas

El [manifiesto de referencias](../../tv-client/artifacts/android-reference-metadata.json) registra SHA-256 de imágenes y fuentes, versiones y comandos. Flutter local **3.41.6**, Dart **3.11.4**; fuentes Roboto regular/bold y MaterialIcons del SDK. No se descargó contenido del proveedor ni se modificó ningún archivo de `lib/` o Android para producir estas imágenes.

| Referencia | Contenido |
| --- | --- |
| [Inicio 1280×720](../../tv-client/artifacts/android-reference-home-1280.png), [960×540](../../tv-client/artifacts/android-reference-home-960.png) | Widgets reales de Inicio, cinco elementos sintéticos de historial y Mi lista vacía. |
| [Películas](../../tv-client/artifacts/android-reference-catalog-1280.png), [segunda fila enfocada](../../tv-client/artifacts/android-reference-catalog-focused-row-1280.png) | Rail compacto y rejilla, búsqueda, chips, rating, metadatos/progreso y foco. |
| [Directo](../../tv-client/artifacts/android-reference-live-1280.png) | Rejilla de ocho columnas a 1280, logos vacíos con placeholder real y distintivo LIVE. |
| [Ficha VOD](../../tv-client/artifacts/android-reference-vod-detail-1280.png), [ficha serie](../../tv-client/artifacts/android-reference-series-detail-1280.png) | Héroe y acciones de producción, sin imágenes remotas. |
| [Acceso inicial](../../tv-client/artifacts/android-reference-login-chooser-1280.png), [formulario Xtream](../../tv-client/artifacts/android-reference-login-xtream-1280.png) | Pantallas reales del login Android; la presencia de una opción aquí no autoriza mostrarla sin implementación web. |
| [Editor de perfil](../../tv-client/artifacts/android-reference-profile-editor-1280.png) | Diálogo real abierto desde el avatar de Inicio: cuenta sintética, campos Xtream, presets y acciones. Las credenciales de la imagen son exclusivamente un fixture, sin red. |
| [Teclado URL](../../tv-client/artifacts/android-reference-keyboard-url-1280.png), [contraseña](../../tv-client/artifacts/android-reference-keyboard-password-1280.png), [búsqueda](../../tv-client/artifacts/android-reference-keyboard-search-1280.png) | Overlay `showTvRemoteKeyboard` de producción sobre el acceso Xtream, con valores de documentación y sin red. La captura fija viewport/MediaQuery1280×720 y DPR1. |
| [Player VOD](../../tv-client/artifacts/android-reference-player-vod-1280.png), [player directo](../../tv-client/artifacts/android-reference-player-live-1280.png) | Controles de producción sobre superficie nativa simulada negra. El VOD recibe duración/posición sintéticas 1:48:00/34:16. |

Los runs RichText sin `fontFamily` explícito pueden conservar el fallback Ahem del motor de pruebas en ciertas líneas del detalle; no se deben copiar los bloques de glifos de esas líneas como parte del diseño. El texto y su estilo se obtienen de la fuente Dart. La tipografía de AppBars y texto normal se cargó explícitamente como Roboto; no se cambió el código de la app para ocultar esta limitación del render de pruebas.

Reproducción de las referencias desde la raíz, con `FLUTTER_ROOT` apuntando al SDK local:

```powershell
$env:FLUTTER_ROOT = Join-Path (Get-Location).Path '.flutter_runtime_writable'
& '.\.flutter_runtime_writable\bin\flutter.bat' test `
  tooling/tv_home_visual_preview_test.dart `
  tooling/catalog_visual_preview_test.dart `
  tooling/android_tv_parity_preview_test.dart `
  --no-pub --reporter expanded --concurrency=1 --dart-define=FORCE_TV_MODE=true
```

Se comprobaron **14 casos de captura**: dos de Inicio, tres del preview de catálogo/detalle existente y nueve del helper nuevo, incluidos el editor de perfil y los tres tipos de teclado ejecutados posteriormente mediante `--plain-name`. `FORCE_TV_MODE=true` proporciona el indicio de TV que desactiva los tickers de badges LIVE y evita configurar UI móvil durante la captura; no constituye detección de hardware ni medición de rendimiento. El helper nuevo usa el punto de inyección `playerManager` ya existente en producción, `reuseCurrentPlayback` y canales de plataforma simulados; no abre URLs multimedia.

## Geometría y estilos de referencia

Las medidas siguientes son píxeles **lógicos** sobre 1280×720, escala de texto 1. A 1920×1080 una escala uniforme 1.5 conserva esta composición. El factor de foco de Flutter puede desplazar el borde uno o dos píxeles; comparar con el mismo control enfocado.

| Área | Medida/estilo real |
| --- | --- |
| Rail Inicio | Ancho 160; margen izquierda 14, arriba/abajo 12; radio 18; gradiente `#111E2B → #0B121C`; borde celeste a 16% de opacidad. Logo 34×34 y “NEXO” 17/900. |
| Rail secciones | Ancho 64; margen izquierda 10; resto igual. Iconos 23; sin rótulos permanentes. Botones 46 de alto. Contenedor principal con márgenes 12/8/14/8 y radio 16. |
| Botón rail Inicio | Alto 48, icono 22, texto 14. Activo: acento sobre `#0D1E2D`; **en foco: fondo celeste, icono/texto negros y borde blanco 2.5**. |
| Cabecera Inicio | Contenido comienza en x≈198; margen 24/16/24/0 tras el rail. Saludo 25/800, texto secundario 12, separación 5. Perfil a la derecha, avatar 32 e indicador de días/infinito. |
| Tres accesos Inicio | `TV en directo`, `Películas`, `Series`; alto 152, padding 18, radio 18, separaciones 14. Icono 22 dentro de caja 36/radio11. Título 20/800 y conteo 13. Foco con borde **blanco 2.5** y gradiente `#173849 → #111D2A`; reposo `#142130 → #0E1621`. |
| Minitarjetas | “Liberar caché” y “Ajustes”; alto 68, radio14, padding horizontal14/vertical10, separación14; icono24, título15/700, subtítulo12, chevron20. |
| Filas Inicio | Encabezados18/900, contador11; botones Mostrar/Ocultar alto36. Continuar viendo usa celda270, fila118, separación14; Mi lista celda270, fila126. |
| Catálogo | AppBar56 en panel; búsqueda TV alto50/radio12 con icono18 y texto14. CategoryBar alto50 a escala1; chips radio20, padding14/8, separación8, texto14, contador12. La búsqueda TV se activa con OK y abre el teclado remoto. |
| Rejilla VOD/series | A 1280, dentro del shell compacto: **6 columnas**; padding16, separación14. En el fixture: tarjetas ≈180×350, avance vertical ≈364 y una parte real de la fila vecina visible. No convertir en tarjetas casi cuadradas. |
| Rejilla directo | A la misma resolución: **8 columnas**, tarjetas ≈132×110 y avance vertical≈125; el logo usa contain y el texto12 ocupa hasta dos líneas. Distintivo LIVE arriba a la izquierda. |
| Tarjeta VOD | Radio14, borde2, radio de imagen12. Póster natural2:3; título14, metadatos12, rating13 con estrella16, barra de progreso4. Foco: borde celeste, fondo `#0D1E2D`, **título blanco** con mayor peso y círculo play44 sobre la imagen. |
| Ficha completa | Toolbar64, back/NEXO/home/search/perfil. Hero padding28; póster168×252 dentro de padding4 y borde/radio16, separación28 a los detalles. Título30/800 y marcador vertical3×36. Metadatos14 en chips padding12/7. |
| Acciones ficha | Caja padding12/radio14; separación12; botón VOD reproducir ancho190, continuar210, Mi lista220×50. Serie reproducir240; selector240 con mínimo220×52. Sinopsis debajo con margen24, título20 y cuerpo16/altura1.55. |
| Editor de perfil | Modal Android de 668×672, x306/y24 en el fixture1280; radio22 y padding24; contenido620. Avatar76, presets48 con separación10; título24, camposTV72 de alto con separación12. Incluye nombre/servidor/usuario/contraseña, alternancia de ocultación y foto de perfil al desplazar. |
| Teclado del mando | Overlay inferior ancho máximo1040, margen18 abajo, radio20 y padding16/12/16/16. URL a1280: x120/y≈275, alto≈427; teclas48, separación6, valor38 y título16. URL incluye fila `http://`/`https://`/`.com`/`.tv`/`www.`; contraseña incluye VER CLAVE. A altura lógica≤600 usa teclas42/separación5. Foco blanco/texto negro, LISTO celeste y Cancelar/Limpiar con color de advertencia. |
| Player | Pantalla completa **sin rail**. Padding44 horizontal,22 arriba,30 abajo. Back48/título22; VOD slider4, thumb7 (foco11), tiempos debajo. Fila inferior con proporción4:3:4. Principal circular62/icon34; secundarios48/icon25. |

`ContentGrid` usa el ancho **disponible dentro de su shell**, no todo el viewport. Sus umbrales TV para VOD/series son 8/7/6/5/4 columnas a anchos ≥1500/1200/950/700/menores; en directo 10/9/8/6/4. La altura VOD se calcula a partir del póster y detalles y se limita para mantener visible la fila vecina. No imponer un número universal de columnas a ambas familias.

## Controles del player: qué existe realmente

El player Android actual dibuja un gradiente negro transparente con stops `0, 0.34, 0.62, 1` y colores `#8A000000, transparente, #30000000, #E9000000`. Arriba muestra volver y título; la parte inferior mantiene información de contenido a la izquierda, transporte al centro y una cápsula de opciones a la derecha.

- **VOD:** anterior, −30 s, reproducir/pausar, +30 s y siguiente; barra/tiempo de reproducción. Principal blanco o celeste en foco; controles secundarios transparentes/blancos con foco circular.
- **Directo:** anterior/siguiente al centro; número/logo/título e indicador de directo a la izquierda. El código Android actual no muestra ahí la pausa VOD. La cápsula incluye Canales cuando existe playlist, subtítulos, audio y aspecto.
- **Series:** acceso a episodios cuando corresponde y shelf inferior de 132 de alto en TV. Los paneles de pistas/canales usan índices y disponibilidad reales; una réplica visual no debe habilitar una API inexistente.
- La lista de canales actual utiliza un panel de ancho38% limitado a420–560, altura72% limitada a360–620, fila46. Sus blur/sombras pueden reducirse en equipos antiguos conservando geometría y foco.

La información secundaria del reproductor muestra NEXO junto con el canal o episodio activo.

## Assets y tipografía

El logo real es [`nexoLogoApp.png`](../../nexoLogoApp.png); el rail usa una miniatura del mismo asset. Los iconos son **MaterialIcons**, no emojis ni pictogramas aproximados: `space_dashboard_rounded`, `live_tv_rounded`, `movie_creation_outlined`, `video_library_outlined`, `tune_rounded`, `refresh_rounded`, `arrow_outward_rounded`, `cleaning_services_rounded`, `play_arrow_rounded`, `closed_caption_rounded`, `audiotrack_rounded`, `aspect_ratio_rounded`, entre otros de esas fuentes.

La familia de app es **Roboto**. Los colores de Theme son necesarios pero no suficientes: los componentes anteriores añaden gradientes, bordes, estados y tipografías propios. Copiar sólo `AppColors` dejó la implementación web anterior con una composición diferente.

## Diferencias de la versión web anterior y aceptación medible

| Comprobación | Diferencia detectada antes del ajuste | Criterio de cierre |
| --- | --- | --- |
| Estructura Inicio | Cabecera horizontal con ocho secciones y cuatro tiles. | Rail ancho y tres accesos principales, dos minis y filas con los mismos órdenes/jerarquías. |
| Estructura catálogos | Cabecera web global, selector de categoría y pósteres cortos. | Rail compacto, AppBar, búsqueda, chips y encabezado; ratio/tamaño de tarjeta y fila vecina iguales al fixture Android. |
| Directo | Reutilizaba seis columnas y geometría de VOD. | Ocho columnas a1280 en el fixture común; logos contain, LIVE y dos líneas de título. |
| Foco | Outline y títulos celestes aplicados globalmente. | Estados propios: blanco en borde Home, fondo celeste/texto negro en rail, borde celeste/título blanco en ContentCard; sin recorte por overflow. |
| Tipografía/iconos | Arial e iconos de texto. | Roboto y MaterialIcons locales; tamaños/pesos especificados, sin glifos rotos. |
| Ficha | Póster de otro tamaño y botones mezclados con cabecera global. | Sin rail; toolbar64, hero y acciones correspondientes; regreso conserva foco/desplazamiento. |
| Player | Banda inferior opaca con botones de texto en una sola fila. | Back/título arriba, slider/tiempos VOD y agrupación4:3:4 abajo; círculos y opciones equivalentes. |
| Búsqueda | Pantalla global separada. | Integración visual por sección. Mantener explícito el alcance real; no fingir un índice global inexistente. |
| Favoritos y Mi lista | Una única colección `favorites` cumplía ambos papeles. | Android distingue estrellas de catálogo (`favoriteIds`) y `watchLaterFor`/Mi lista. Documentar o implementar esa separación; no declarar paridad funcional de ambas colecciones por cambiar etiquetas. |
| Datos/conteos | Hasta 0.3.0 el cliente abría la primera categoría. | Desde 0.3.1, Todo carga el catálogo completo del tipo seleccionado dentro de los límites de memoria. Las categorías son filtros explícitos. |
| Login | Formulario web genérico con claims ajenos al acceso activo. | Adoptar split de marca/formulario Xtream y controles coherentes. No mostrar M3U/Data Local/demo como opciones funcionales si no están implementadas para TV. |

Para comparar sin sesgos: usar viewport1280×720, escala1, misma fuente instalada, fixtures con los mismos títulos/conteos, misma tarjeta enfocada y mismo scroll. Registrar rectángulos DOM contra la referencia, permitir como criterio inicial **±4 píxeles lógicos** en límites/posiciones y **±1 píxel** en tamaño tipográfico, comprobar recortes y overlays visualmente. El informe automatizado comprueba los rectángulos indicados; no convierte esos criterios en una certificación de igualdad de todas las pantallas.

La aceptación requiere capturas del cliente ajustado y repetir navegación con flechas/OK/Atrás, foco restaurado, textos largos, categorías, fichas y controles. Después debe validarse en webOS/Tizen real durante reproducción y tras navegación repetida. Los tests de contrato o el cambio de CSS no acreditan por sí solos que la interfaz sea igual ni que el pipeline del TV reproduzca correctamente.

## Comparación del cliente ajustado

La herramienta [`qa-android-parity.cjs`](../../tv-client/tools/qa-android-parity.cjs) ejecuta el cliente real en Chrome PC a 1280×720 con un servidor sintético local. Reutiliza los títulos y los cinco elementos de historial del fixture Flutter, carga Roboto y MaterialIcons locales y compara los rectángulos DOM con los `RenderBox` exportados de los widgets de producción. Los límites de foco se registran también con sus transformaciones pintadas; para comparar el contenedor exterior se neutraliza su transformación de manera síncrona y se restablece antes de capturar.

El [informe de geometría](../../tv-client/artifacts/android-parity-results.json) registra el instante de ejecución y hashes de las seis fuentes del cliente. La [galería comparativa](../../tv-client/artifacts/android-parity-comparison.html) reúne Inicio, catálogo, editor de perfil, ficha VOD y controles VOD/directo del cliente junto a la referencia Flutter. Los rectángulos de ficha/perfil/player no están automatizados y los fixtures de título/servidor se generaron por separado; su comparación sigue siendo visual. Ambos players usan una superficie negra simulada, metadatos 1:48:00 y posición VOD 34:16, sin decodificación ni conexión multimedia.

La versión **0.3.0** mantuvo las **13 medidas de Inicio y catálogo dentro de ±4 píxeles lógicos** el 5 de noviembre de 2026 en Guayaquil. La mayor diferencia fue 0,01 px. El navegador cargó las fuentes requeridas y registró cero errores de página y cero solicitudes multimedia. Pasaron 98 pruebas Node y 18 escenarios de navegador. Las medidas corresponden a la fuente de los paquetes `6dfa94e6…ae96`. [Comparación y hashes](../../tv-client/artifacts/android-parity-results.json).

Se implementó la separación funcional **Favoritos de catálogo** (`starred`) y **Mi lista** (`favorites`). Las pruebas comprueban toggles independientes, IDs de distintos tipos, persistencia y separación de cuentas, rechazo de campos sensibles y límites de 100 elementos por colección dentro de la cuota UTF-8 de 120 KB por cuenta. El navegador comprueba pulsación larga para la estrella, filtro Favoritos y retirada de Mi lista desde la ficha con actualización inmediata al volver.

El avatar de cabecera abre el editor modal; Ajustes sigue disponible en el rail. El E2E comprueba ocho presets, guardar nombre/avatar, cancelar sin mutar el estado y devolver el foco al avatar. Los campos servidor/usuario/contraseña se cargan sólo en propiedades del input, con alternancia de ocultación. Cambiar acceso valida primero una API candidata; una validación rechazada conserva la cuenta anterior y se comprueba una consulta nueva mediante esa cuenta. Cancelar descarta el candidato; una validación correcta cambia el acceso y conserva nombre/avatar y colecciones permitidas en el nuevo namespace. El ensayo confirma que guardar sólo nombre/avatar no vuelve a autenticar y que ningún acceso original, candidato fallido o aceptado aparece en localStorage. La foto personalizada de Android queda fuera de esta edición. En el perfil conservador el fondo del modal es opaco para reducir transparencias; esa diferencia visual está prevista para equipos antiguos.

La búsqueda sigue limitada a categoría/tipo cargados. Los conteos desconocidos no se presentan como un total global; esta diferencia de datos debe conservarse explícita aunque la geometría y los controles sigan el diseño Android. El registro automatizado no prueba el renderizado idéntico de cada glifo, imagen, pantalla, modelo de TV o estado de reproducción. Ninguna captura sintética acredita decodificación, primera imagen, RAM o respuesta del mando físico.

Las capturas históricas del teclado corresponden a las versiones anteriores. Desde 0.3.3 los campos editables abren el teclado nativo de cada plataforma y su geometría queda fuera de la comparación con Android. Las pruebas de navegador simulan eventos de IME para comprobar el campo activo y el foco. [Pruebas de entrada](../../tv-client/artifacts/keyboard-results.json), [teclado webOS](https://webostv.developer.lge.com/develop/guides/virtual-keyboard), [IME Samsung](https://developer.samsung.com/smarttv/develop/guides/user-interaction/keyboardime.html).

Reproducir la comparación desde `tv-client/`:

```powershell
npm test
npm run check
npm run test:browser
node tools/qa-android-parity.cjs
```
