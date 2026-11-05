# NEXO para webOS TV y Tizen TV

La copia de desarrollo conserva estas notas y las instrucciones de compilación. Los enlaces a paquetes, registros y evidencias generados se refieren a resultados locales de cada prueba.

NEXO comparte fuentes JavaScript ES5 y usa adaptadores de reproducción por plataforma. El cliente TV es independiente del proyecto Flutter. Usa el nuevo logo de NEXO y conserva los flujos de catálogo y reproducción. Cada instalación guarda sus propias preferencias. Los paquetes incluyen contenido demo local.

**Estado de compatibilidad:** candidato documental a LG webOS TV 1.x y Samsung Tizen TV 2.3. Ninguna TV física ha sido comprobada en esta entrega. No todos los formatos ni modelos de una generación son equivalentes. Ver [evidencia LG](../docs/tv/LG_EVIDENCE.md) y [evidencia Samsung](../docs/tv/SAMSUNG_EVIDENCE.md). El candidato NetCast 4.0–4.5 usa un ZIP separado y sigue pendiente de instalación física. Samsung Legacy/Orsay requiere otro desarrollo.

## Compilación reproducible

Herramientas verificadas en este entorno: Node 22.22.2, npm 11.17.0 con lockfile; Python 3.14.4 + Pillow 12.2.0 para reescalar el logo de NEXO; `@webos-tools/cli` 3.2.6; Tizen CLI 2.5.25 en `C:\tizen-studio\tools\ide\bin\tizen.bat`. Las dependencias npm quedan fijadas en package-lock.json.

Desde esta carpeta, en PowerShell:

```powershell
npm ci
python -m pip install Pillow==12.2.0
npm run check
npm test
npm run build
npm run serve
```

`serve` escucha sólo en [localhost:8080](http://127.0.0.1:8080); acepta `-- --port 8081` o `PORT`. Es una vista de navegador PC, no un emulador del decodificador. No expone archivos del repositorio, certificados o dependencias. Ejecutar build antes de serve para incluir assets y CSP de plataforma; `NEXO_PYTHON` permite elegir otro ejecutable Python.

`check` analiza toda `src/` con Acorn ES5, valida versiones/requisitos de manifiestos y busca patrones de secretos fijos sin mostrar sus valores. No sustituye una revisión de secretos, una validación XML de SDK ni una prueba TV. Build copia las fuentes sin depender de CDN: `dist/webos/` y `dist/tizen/`. Sólo Samsung recibe el script nativo `$WEBAPIS/webapis/webapis.js`. `build-info.json` registra hash de fuente y declara `physicalQualified: false`.

## Paquetes y firma

```powershell
.\tools\package.ps1 -TizenProfile PERFIL_SAMSUNG
.\tools\package.ps1 -Platform tizen -TizenProfile PERFIL_SAMSUNG
```

El script ejecuta build y crea `packages/`; `build-report.json` enumera artefactos, SHA-256, estado de firma y comprobación física. No instala ni publica. Código de salida 2 significa que al menos una plataforma queda bloqueada; conservar el informe para identificarla. `-SkipBuild` sólo es adecuado si se acaba de verificar el dist actual.

Indica el nombre de tu perfil local de firma Samsung con `-TizenProfile` o con la variable de entorno `NEXO_TIZEN_PROFILE`. El script comprueba la vigencia de los certificados públicos embebidos. El DUID y la confianza del firmware se verifican en cada dispositivo.

El empaquetado de NEXO 1.0.0 genera los siguientes archivos en `packages/`.

- [LG IPK 1.0.0](packages/com.nexo.player.tv_1.0.0_all.ipk).
- [Samsung WGT firmado 1.0.0](packages/NEXO_TV_1_0_0.wgt).
- [ZIP de fuentes Samsung para reconstruir y firmar](packages/soporte/nexo-tizen-source-UNSIGNED.zip).
- [Informe de empaquetado](packages/build-report.json), [verificación de contenido Samsung](packages/tizen-content-verification.json) e [informe de herramientas](packages/toolchain-report.json).

Para el IPK de NEXO 1.0.0, usa una ficha de NEXO en LG Seller Lounge. Introduce `1`, `0`, `0` en **Versión del archivo**. El campo **SDK** corresponde a la plataforma de servicio. [Metadatos de LG](https://webostv.developer.lge.com/develop/references/appinfo-json).

### Carga en Samsung Seller Office

El WGT de NEXO declara `http://tizen.org/feature/screen.size.all` en `config.xml`, en el elemento `feature` de `widget`. [Ejemplo oficial para Samsung Smart TV](https://github.com/SamsungDForum/SampleWebApps-Content/blob/master/config.xml).

En una ficha nueva para NEXO, carga `NEXO_TV_1_0_0.wgt` desde **Applications → App Package → Upload**. Samsung pide mantener el mismo ID de Tizen y cambiar el número de versión para las actualizaciones. [Registro de paquetes](https://developer.samsung.com/tv-seller-office/guides/applications/registering-application.html) · [Reglas de versión](https://developer.samsung.com/tv-seller-office/checklists-for-distribution/launch-checklist.html).

### Historial previo al cambio de marca

Las mediciones de las versiones 0.3.x se hicieron antes del cambio de marca. Sirven de referencia para la base compartida. La validación de NEXO se registra con sus propios IDs y paquetes.

La versión 0.3.0 reutiliza las tarjetas y portadas entre filas, mantiene el foco dentro del catálogo al desplazarlo con el puntero y limita la descarga de imágenes a dos solicitudes simultáneas. Mejora el contraste y el foco de búsqueda, ajustes y reproductor. Los perfiles antiguos y las preferencias de movimiento o transparencia reducidos activan efectos más ligeros.

La versión 0.3.1 abre el catálogo completo en Directo, Películas y Series. El selector de categorías reduce el alcance cuando el usuario lo elige. Volver de la suspensión enfoca Reanudar y requiere OK. AVPlay usa su reloj nativo y detecta si el tiempo deja de avanzar.

La versión 0.3.2 incorporó los totales y las portadas de Continuar viendo en Inicio. Cada serie aparece con su episodio más reciente y el historial conserva el avance de cada capítulo. Desde el reproductor, Episodios recupera la temporada al reanudar desde Inicio. Mantener OK actualiza la tarjeta enfocada y Arriba lleva al acceso al perfil desde las tarjetas principales.

Desde la versión 0.3.3, los campos de conexión, búsqueda y perfil usan el teclado nativo de webOS o Tizen. Al editar, la interfaz reserva espacio y desplaza el campo si el teclado lo cubriría. Las pruebas de teclado de versiones anteriores corresponden al componente retirado. [Teclado webOS](https://webostv.developer.lge.com/develop/guides/virtual-keyboard), [IME Samsung](https://developer.samsung.com/smarttv/develop/guides/user-interaction/keyboardime.html).

Con 0.3.3, el mando virtual abrió el teclado nativo sobre el campo de contraseña en LG webOS TV 26 Simulator y Samsung Tizen 10 Emulator. El campo quedó visible durante la escritura y recuperó el foco de navegación al cerrar el teclado. También se aprobaron 104 pruebas unitarias y 18 escenarios de navegador. [Informe de verificación 0.3.3](packages/package-verification.json).

La verificación de 0.3.1 observó cinco canales con el WGT en Tizen 10. En webOS TV 26 Simulator se comprobó Todo con 96 canales, el filtro Nacionales con 9 y el regreso a Todo. Se reprodujeron cinco canales mediante el puente local, con cuatro cambios y cero pausas de al menos un segundo tras el primer cuadro. La prueba física sigue pendiente. El catálogo real mostró también 895 películas y 131 series. [Prueba Samsung](artifacts/tizen-0.3.1-live-zap.json), [prueba LG](artifacts/lg-0.3.1-simulator-live-zap.json), [catálogo real](artifacts/catalog-0.3.1-provider.json).

### Verificación de paquetes

Desde esta carpeta, genera y verifica el paquete de Samsung con estos comandos.

```powershell
.\tools\package.ps1 -Platform tizen -TizenProfile PERFIL_SAMSUNG
python .\tools\verify-packages.py --version 1.0.0 --platform tizen
```

El verificador escribe `packages/tizen-content-verification.json` y falla ante versiones o hashes antiguos, archivos inesperados, divergencias respecto a fuentes y `dist`, o digests de contenido incorrectos. Cuando empaquetes ambas plataformas juntas, usa `python .\tools\verify-packages.py --version 1.0.0` para generar `packages/content-verification.json`. El build elimina únicamente los archivos generados identificados y los metadatos de empaquetado Tizen inventariados. Si encuentra un archivo desconocido, lo conserva y bloquea la salida. `-SkipBuild` elimina esos metadatos SDK antes de crear el ZIP de fuentes para evitar que se incorporen firmas previas.

- **LG** usa ares-package oficial y el perfil `tv`. Restaura el perfil previo del CLI si era distinto. El ID de desarrollo es `com.nexo.player.tv`.
- **Samsung:** usa el perfil existente indicado con `-TizenProfile` o `NEXO_TIZEN_PROFILE`. No lee ni exporta claves/contraseñas. Sólo se informa WGT firmado si el SDK termina correctamente y el archivo contiene firmas de autor y distribuidor. La instalación puede seguir fallando si el distribuidor no autoriza el DUID del TV, la cadena no es válida para ese firmware o faltan permisos. Conservar el certificado de autor para actualizaciones. App ID `NexoPlayTv.NEXO`, package `NexoPlayTv`, mínimo del manifiesto 2.3.
- **Fuente Samsung.** El ZIP en `packages/soporte/` sirve para generar y firmar un WGT con el SDK de Samsung.

Estos IDs crean instalaciones y fichas de tienda independientes. Las cuentas, preferencias e historial anteriores permanecen en su instalación original. Confirma la disponibilidad de los IDs en las cuentas Seller antes de publicar NEXO. Para actualizar NEXO, sube simultáneamente la versión de `package.json`, `appinfo.json` y `config.xml`. La firma puede introducir timestamps y datos del perfil: el código/dist es reproducible; no se promete identidad binaria de firmas entre ejecuciones.

## Instalación y actualización LG

En la TV, instalar la app oficial Developer Mode, iniciar sesión con la cuenta LG, activar modo desarrollador/servidor de claves y mantener PC/TV en la misma red. En el CLI local:

```powershell
.\node_modules\.bin\ares-setup-device.cmd
.\node_modules\.bin\ares-novacom.cmd --device LG_PRUEBA --getkey
.\node_modules\.bin\ares-install.cmd --device LG_PRUEBA .\packages\com.nexo.player.tv_1.0.0_all.ipk
.\node_modules\.bin\ares-launch.cmd --device LG_PRUEBA com.nexo.player.tv
.\node_modules\.bin\ares-inspect.cmd --device LG_PRUEBA --app com.nexo.player.tv
```

Introducir datos de red y passphrase sólo en el diálogo local del CLI; no copiarlos a archivos del proyecto. El dispositivo configurado `LG_PRUEBA` es un ejemplo. Para actualizar, aumentar versión y volver a instalar el mismo app ID; comprobar conservación de preferencias en el equipo. Una sesión Developer Mode caducada y una desinstalación no equivalen a actualizar. La instalación en webOS 1.x depende de que ese modelo/firmware permita el flujo de desarrollo actual; no se ha comprobado.

Obtener consola y errores de la app mediante Web Inspector (`ares-inspect`). No aplicar `ares-log` de OSE a una TV comercial. Registrar medidas sin URLs/credenciales. [CLI oficial LG](https://webostv.developer.lge.com/develop/tools/cli-dev-guide).

## Instalación y actualización Samsung

En Apps activar Developer Mode mediante el procedimiento correspondiente al modelo, configurar IP del PC y reiniciar TV si lo solicita. PC/TV en la misma red. En Certificate Manager seleccionar **Samsung / TV**, incluir el DUID y permitir instalar aplicaciones en Device Manager. Generar el WGT con ese perfil.

```powershell
& 'C:\tizen-studio\tools\sdb.exe' connect IP_DE_LA_TV:26101
& 'C:\tizen-studio\tools\sdb.exe' devices
& 'C:\tizen-studio\tools\ide\bin\tizen.bat' install -s SERIAL_DE_DEVICES -n 'NEXO_TV_1_0_0.wgt' -- .\packages
& 'C:\tizen-studio\tools\ide\bin\tizen.bat' run -s SERIAL_DE_DEVICES -p NexoPlayTv.NEXO
```

Sustituir sólo los placeholders por los datos mostrados localmente. Para depurar, importar `dist/tizen` como proyecto web en Tizen Studio o la extensión oficial, ejecutar **Debug As / Tizen Web Application** y usar Web Inspector. No prometer `sdb dlog`/root: Samsung documenta que las TV comerciales no exponen esos logs del sistema. Para actualizar usar mismos IDs y autor, subir versión, reempaquetar y volver a instalar. Verificar pérdida/conservación de datos físicamente; la documentación de pruebas advierte que aplicaciones de desarrollo pueden desaparecer al apagar/desconectar. [TV Device](https://developer.samsung.com/smarttv/develop/getting-started/using-sdk/tv-device.html), [CLI Samsung](https://developer.samsung.com/smarttv/develop/getting-started/using-sdk/command-line-interface.html), [Testing Q&A](https://developer.samsung.com/smarttv/develop/faq/application-testing.html).

En la prueba histórica con el WGT 0.3.0 en `emulator-26101`, OK abría el teclado anterior y la aplicación devolvía el foco al campo al cerrarlo. La versión 0.3.3 usa el IME nativo que Samsung habilita por defecto. Samsung documenta limitaciones de visualización del IME en el emulador. [Configuración del IME](https://developer.samsung.com/smarttv/develop/guides/user-interaction/keyboardime.html), [FAQ de interacción](https://developer.samsung.com/smarttv/develop/faq/user-interaction.html).

No instalar WGT copiándolo a USB. Un flujo de demostración TMG requiere herramientas/licencia Seller Office diferentes. Un paquete firmado aquí no implica que Samsung haya admitido ese app ID/grupo/región en tienda.

Antes del cambio de marca se arrancó en este equipo la VM existente **T-samsung-10.0-x86_64**, se instaló y ejecutó el WGT con éxito y se abrió el endpoint de inspección (Chromium 130). Para repetir el arranque: `C:\tizen-studio\tools\emulator\bin\em-cli.bat list-vm` y `em-cli.bat launch -n T-samsung-10.0-x86_64`. Usar `sdb devices` para obtener el serial, sin asumirlo fijo. Esto comprueba el flujo de desarrollo en **Tizen 10.0 emulado**, no modelos físicos ni versiones antiguas.

El informe de emulador de la fase previa registra login/ficha/foco y avance de reloj de AVPlay con HLS, TS y VOD. Los tiempos a señal nativa fueron 5637/582/861 ms; no se probó fotograma visible, audio audible, latencia de emisión ni liberación aislada XUI. Esa prueba CDP corresponde al hash `c4dba314e600872406fd42693e71367f583d8825de48e805b3185c75c8e3ac41` y no se atribuye al payload 0.2.0 con teclado `1ac3c846…a4fb7`. Ver `artifacts/tizen-emulator-results.json` y el estado actual en la matriz; esos resultados no deben presentarse como reproducción físicamente certificada.

El adaptador AVPlay conserva los subtítulos dibujados por el reproductor nativo mediante `setSilentSubtitle(false)`. Según la API, en ese modo la app no recibe sus eventos; una segunda capa HTML podría duplicarlos. Cambiar/desactivar sigue siendo explícito; validar cada formato y pista en TV. [AVPlay API](https://developer.samsung.com/smarttv/develop/api-references/samsung-product-api-references/avplay-api.html).

## Red y almacenamiento

Los manifiestos permiten peticiones a proveedores HTTP/HTTPS seleccionados por el usuario; la CSP limita scripts al paquete y reserva red externa para conexiones, medios e imágenes. `access origin="*"` en Tizen es necesario para proveedores configurables y debe revisarse al publicar si se fija una lista de orígenes. No habilita CORS, no corrige certificados TLS antiguos y no cifra HTTP. Los servidores deben admitir el origen de una app empaquetada y los formatos del modelo.

LG appinfo usa campos documentados para TV: no se inventa `minWebOSVersion` ni permisos de OSE. `disableBackHistoryAPI` entrega Atrás a la app. `requiredACG: ["systemconfig.query"]` declara la consulta getSystemInfo: LG documenta ACG no soportado hasta webOS 25, optativo en 26 Re:New y obligatorio desde 27; la tolerancia del manifiesto en equipos antiguos también se prueba físicamente. La candidatura 1.x está en la matriz, no se presenta como un mínimo físicamente probado del paquete. [appinfo oficial](https://webostv.developer.lge.com/develop/references/appinfo-json), [ACG oficial](https://webostv.developer.lge.com/develop/guides/acg-guide).

No introducir credenciales en fuentes, URLs de ejemplo, manifest, capturas ni reportes. Las cuentas se introducen en la app; el almacenamiento local de un TV no debe considerarse una caja fuerte. Las comprobaciones de cuota, red, certificados y borrado de cuenta requieren las mismas pruebas por firmware que el reproductor.

El cliente limita metadatos a dos XHR activos, comparte solicitudes iguales y aplica un único reintento tras 1500 ms para HTTP 429/502/503/504 de catálogos/categorías/fichas. La espera no ocupa conexión; cancelar la consulta o cambiar/cerrar cuenta también cancela el reintento. Login, errores 401/403 y fallos de red sin señal HTTP conocida no se reintentan. El reproductor conserva recuperación manual para no anular un posible Kill administrativo indistinguible de un fallo de red.

## Modo demo sin cuenta

Selecciona **Modo demo sin cuenta** en la pantalla de conexión. En **En directo**, abre *Costa al amanecer* y usa Siguiente para pasar a *Órbita*. En **Películas**, abre *Ciudad de neón*. En **Series**, abre *Rutas de luz* y usa el selector de temporadas para probar sus episodios. Para regresar a la conexión, entra en **Ajustes → Salir del modo demo**.

Las muestras son clips MP4 H.264/AAC incluidos en la app. Las tarjetas de En directo reproducen clips de duración fija para probar el cambio de canal. El modo demo mantiene su historial y sus favoritos en memoria durante la sesión. **Conectar** abre el flujo Xtream, donde cada usuario introduce su propio servidor.

En la descripción para revisión, documenta el acceso a la demo y su alcance de reproducción local. Samsung puede requerir una cuenta de prueba por grupo de modelos para comprobar el inicio de sesión y los flujos de red. Para esa revisión se puede usar un servicio QA independiente con contenido autorizado. [Información de verificación de Samsung](https://developer.samsung.com/tv-seller-office/guides/applications/entering-application-information.html#entering-verification-information).

## Aceptación y tiendas

Antes de declarar un modelo soportado, probar instalación y actualización, arranque y conexión, teclado nativo, mando completo y foco, formatos reales, sesiones XUI/Kill, 100 cambios de canal, reproducción prolongada, pérdidas de red, suspensión, audio, subtítulos, memoria y caché tras navegar repetidamente durante la reproducción. Medir apertura y retraso de programación por separado. La matriz física permanece pendiente hasta obtener resultados por equipo. [Protocolo y medición de retraso de RTS](../docs/tv/VALIDATION.md).

El login con proveedor editable y el acceso a orígenes configurables son funciones del cliente, **no una evidencia de aceptación en tienda**. Hay que explicar al evaluador el servicio y suministrar cuentas de prueba con acceso a funciones/contenido; una función inaccesible impide completar QA. Confirmar disponibilidad de grupos/regiones con la cuenta Seller. [Samsung Certification Q&A](https://developer.samsung.com/tv-seller-office/faq/certification-process.html).

| Área | Preparación pendiente de tienda |
|---|---|
| Identidad y servicio | IDs definitivos, titular Seller, soporte, países y clasificación del servicio/contenido. Samsung solicita información del vendedor y cuentas de prueba donde exista login. [Service Information](https://developer.samsung.com/tv-seller-office/guides/applications/entering-application-information.html). |
| Privacidad | Política pública que explique cuentas, historial, proveedor elegido, almacenamiento/borrado y quién recibe datos. Completar Data Safety de LG; revisar consentimiento y tratamiento antes de someter. [LG Privacy Guideline](https://webostv.developer.lge.com/develop/guides/privacy-guideline). |
| Derechos y catálogo | El titular debe aportar la información de derechos, alcance territorial y procedencia del servicio que corresponda a la revisión. El cliente configurable no determina esos datos ni garantiza la aceptación comercial. |
| QA y gráficos | Pruebas físicas por grupo, material Seller, foco/mandos, checklist y evidencia. LG requiere adjuntar su self-checklist; un fallo debe corregirse antes del envío. [LG App Self Checklist](https://webostv.developer.lge.com/distribute/app-self-checklist). Samsung comprueba login/logout, error de cuenta y opción recordar cuando exista. [Account Checklist](https://developer.samsung.com/smarttv/develop/development-checklist/account.html). |
| Sistemas anteriores | Samsung no admite nuevas presentaciones Legacy/Orsay; el SDK antiguo no reabre esa vía. NetCast también requiere evaluación separada de sus herramientas/distribución. [Samsung Registration Q13](https://developer.samsung.com/tv-seller-office/faq/application-registration.html). |

Estos artefactos están preparados para revisar y probar; **la entrega no está calificada para certificación** y no publica aplicaciones.

## Dependencias de herramientas

Al 4 de noviembre de 2026, `npm audit` conserva **10 avisos** (1 crítico, 4 altos y 5 moderados), localizados bajo dependencias del CLI oficial `@webos-tools/cli` 3.2.6. Se intentó la corrección compatible sin `--force`; no se aplican overrides arbitrarios ni un downgrade del SDK. Es un pendiente del entorno de desarrollo que debe revisarse antes de integrarlo en un pipeline compartido.

El CLI y `node_modules` **no se incluyen** en IPK/WGT; build copia una lista acotada de archivos. El servidor de previsualización propio usa Node HTTP y escucha sólo localhost. No se usa ni se expone `ares-server` a una red remota. Esto limita la superficie del flujo empleado, sin presentar las dependencias de herramientas como libres de vulnerabilidades.
