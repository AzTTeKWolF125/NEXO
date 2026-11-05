# IPTV feature module

Este directorio contiene la implementación aislada del backend IPTV (Xtream, M3U, EPG).
Solo servicios y modelos; no modifica la UI existente.

Ficheros principales:
- `network/` - cliente HTTP y cliente Xtream
- `services/` - servicios como `AuthService`
- `repository/` - `IptvRepository` como fachada para la app
- `local/` - cache en memoria
