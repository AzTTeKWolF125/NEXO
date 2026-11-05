# NEXO

Código de NEXO para Android, Android TV y Windows, junto con el cliente de televisores LG y Samsung. La raíz conserva el proyecto Flutter y el cliente de televisores tiene sus propios comandos y dependencias.

| Carpeta | Qué contiene |
| --- | --- |
| `lib/`, `android/`, `windows/` | Aplicación Flutter, código nativo, recursos y dependencias de ejecución |
| `ios/`, `macos/`, `linux/`, `web/` | Proyectos de plataforma conservados para desarrollo |
| `test/`, `integration_test/` | Pruebas Flutter y de integración |
| [tv-client](tv-client/README.md) | Cliente JavaScript ES5, modo demo, adaptadores y empaquetado para webOS, Tizen y el candidato NetCast |
| [docs/tv](docs/tv/README.md) | Arquitectura, cobertura, evidencias y matriz para pruebas físicas |
| `scripts/`, `tool/`, `tooling/`, `installer/` | Utilidades de compilación, pruebas y empaquetado |
| [distribution/tiendas](distribution/tiendas/README.md) | Imágenes y documentos para las fichas de LG y Samsung |

## Trabajar desde casa

1. Inicia sesión en GitHub Desktop con la cuenta que tiene acceso al repositorio privado.
2. Abre **File → Clone repository**, elige el repositorio privado `NEXO` y selecciona una carpeta de trabajo. Abre esa carpeta en Codex o en tu editor.
3. Antes de editar, usa **Fetch origin** y **Pull origin** si hay cambios. Cuando termines, revisa los cambios, crea un commit y usa **Push origin**.

### Aplicación Flutter

El entorno de referencia usa Flutter 3.41.6 y Dart 3.11.4. Para Windows, instala Visual Studio con **Desarrollo para el escritorio con C++**. Para Android, instala Android Studio y el SDK Android 36. Comprueba el entorno con `flutter doctor -v`.

```powershell
flutter pub get
flutter test
flutter run -d windows
flutter build apk --debug
```

Para ejecutar en un teléfono o Android TV conectado, busca su identificador con `flutter devices` y usa `flutter run -d IDENTIFICADOR`. La aplicación Flutter declara la versión `2.1.0+35` en `pubspec.yaml`. Los proyectos iOS y macOS requieren macOS y Xcode.

### Televisores LG y Samsung

Instala Node.js 22 o posterior y Python 3. Usa npm con el lockfile incluido.

```powershell
cd tv-client
npm ci
python -m pip install Pillow==12.2.0
npm run check
npm test
npm run build
npm run serve
```

Abre la dirección local que imprime el último comando y usa el modo demo. Para probar los emuladores o empaquetar para tiendas, instala los SDK de LG y Samsung y sigue la guía del cliente TV. El cliente TV declara la versión `1.0.0`.

## Identificadores de NEXO

| Plataforma | Identificador |
| --- | --- |
| Android y Android TV | `com.nexo.player` |
| iOS, macOS y Linux | `com.nexo.player` |
| Windows | `nexo.exe` |
| LG webOS | `com.nexo.player.tv` |
| Samsung Tizen | `NexoPlayTv.NEXO` |

Los identificadores nuevos de Android, Apple y TV crean aplicaciones independientes. Para distribuir NEXO, registra las fichas y la firma correspondientes a la nueva aplicación. La cuenta y el catálogo se configuran desde la nueva instalación.

## Configuración local y publicación

Configura el servidor y la cuenta de prueba en la aplicación, o usa el modo demo del cliente TV. Conserva las credenciales, copias de la base local y datos de cada dispositivo en el equipo correspondiente.

Configura la firma de Android y Samsung en el entorno local. Para futuras actualizaciones de NEXO, conserva las llaves originales de su primera publicación. Android lee `android/key.properties` y Samsung usa un perfil local de Tizen Studio. Completa los requisitos de SDK, dispositivos y herramientas de cada script en tu equipo. Las utilidades de releases anteriores pueden requerir los insumos de esa entrega, como un paquete base o un compilador específico.

Los SDK, dependencias descargadas, binarios de publicación, resultados de QA y paquetes generados se reconstruyen localmente. Las bibliotecas nativas de Android que usa el reproductor y el Gradle Wrapper se conservan como insumos de compilación.
