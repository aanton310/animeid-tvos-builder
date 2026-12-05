# AnimeID para Apple TV 4K (`tvOS`)

Aplicación nativa para **Apple TV 4K** (tvOS 18 / tvOS 26 / última versión de firmware) conectada a **animeid.online**, diseñada sin WebKit ni scripts de publicidad: extrae los enlaces directos (VOE HLS / MediaFire MP4) y los reproduce de forma nativa en `AVPlayerViewController` con **cero anuncios ni popunders**.

## Características
- **100% libre de publicidad y popunders**: no usa navegador web ni ejecuta scripts publicitarios (`intellipopup`, `acscdn`, etc.).
- **Reproductor nativo Apple TV 4K (`AVPlayerViewController`)**: soporte para control remoto Siri Remote, adelantar/retroceder, metadatos en pantalla y audio espacial.
- **Secciones completas de AnimeID**:
  - **Inicio**: carrusel de destacados, últimos episodios y ranking.
  - **Directorio**: filtros por Recientes, Subtitulado, Audio Latino, Películas y En emisión con paginación.
  - **Latino**: catálogo directo en Audio Latino.
  - **Emisión**: calendario semanal de estrenos.
  - **Buscar**: búsqueda nativa con teclado de Apple TV.
- **Assets oficiales para tvOS (`AnimeID.brandassets`)**: icono de AnimeID en capas (`400x240`, `800x480`, `1280x768`) y banners Top Shelf (`1920x720`, `2320x720`).

## Descargar el `.ipa` para tvOS
1. Ve a la pestaña **Actions** en GitHub y entra en la última ejecución de **Build AnimeID tvOS Unsigned IPA**.
2. Descarga el artefacto **`AnimeIDTV-unsigned-ipa`**.
3. Instala `AnimeIDTV-unsigned.ipa` en tu Apple TV 4K mediante Sideloadly, Xcode o tu herramienta de firma para tvOS.
