# NEXO — plan para Xtream local y Google Play

## Xtream local sin una IP embebida

La aplicación cliente nunca puede ocultar por completo el destino que usa en
tiempo de ejecución, pero sí puede evitar que la IP quede fija dentro del APK.

Orden recomendado:

1. Publicar un endpoint HTTPS propio de configuración/activación.
2. La app envía una instalación o cuenta autorizada, nunca la contraseña Xtream
   a servicios de terceros.
3. El endpoint devuelve el portal habilitado y una vigencia corta.
4. Guardar la respuesta cifrada y renovarla solo al vencer.
5. Permitir rotación o revocación del portal desde el panel.

Para una red estrictamente local, la alternativa más privada es anunciar el
servidor mediante mDNS/Android NSD con un nombre como `nexo.local`. Así no se
incluye una IP en el APK y la app descubre el host dentro de la LAN.

FTSOL en NEXO ANTIGUO combina una aplicación IPTV personalizada con servicios
de activación/configuración. No vuelve secreto el servidor: traslada su
resolución a un panel remoto y permite cambiarlo sin publicar otro APK.

## Variante recomendada para Google Play

- Compilar una variante `playStore` sin portal preconfigurado.
- Ocultar `XTREAM LOCAL` en esa variante.
- Solicitar al usuario su proveedor/portal o usar únicamente una demo propia.
- Desactivar descargas en la variante pública salvo que exista autorización
  verificable para descargar el contenido.
- Usar capturas y una cuenta de revisión con contenido propio o de dominio
  público.
- Publicar política de privacidad dentro de la app y mediante URL pública.
- Completar Data Safety y App Access con credenciales reutilizables.
- Distribuir mediante AAB y Play App Signing.

## Rendimiento y protección del panel

- Deduplicar solicitudes idénticas en curso.
- Servir primero el catálogo persistido y actualizar en segundo plano.
- Iniciar solicitudes con una cadencia corta y controlada.
- Aumentar automáticamente la espera ante HTTP 403, 429 o 503.
- Respetar `Retry-After` y aplicar cooldown.
- Mantener una única reproducción: detener, reiniciar y liberar el reproductor
  anterior antes de abrir el siguiente.
