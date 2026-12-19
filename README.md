# ProLens — cámara profesional para iPhone

App nativa (SwiftUI + AVFoundation, iOS 17+) inspirada en las mejores apps pro de fotografía
(controles tipo Halide / ProCamera / Blackmagic Camera), escáner, editor completo y protección de documentos. Todo funciona sin internet ni cuentas.

## Funciones

### Control manual real del sensor
| Control | Detalle |
|---|---|
| **ISO** | Rango real del sensor de cada lente, dial logarítmico |
| **Obturador** | 1/8000 s a 1 s en tercios de paso (según el lente) |
| **Compensación EV** | ±3 EV en pasos de 1/3 |
| **Balance de blancos** | 2500–10000 K + presets (sol, nublado, tungsteno, sombra, fluorescente) |
| **Enfoque manual** | Posición del lente 0–1, con **focus peaking** |
| **Zoom** | Pellizco o dial, por lente físico (0.5x / 1x / 2–5x / selfie) |
| **Fotómetro** | Indicador de sub/sobreexposición en modo manual |

### Formatos y captura
- **HEIF, JPEG, RAW (DNG Bayer), RAW+HEIF y Apple ProRAW**
- **48 MP** en los iPhone que lo soportan
- **Bracketing** de 3 exposiciones (±2 EV en automático, ×¼ / ×1 / ×4 en manual)
- Flash, linterna y temporizador 3 s / 10 s
- **Video** 1080p/4K a 24–120 fps, HEVC, estabilización cinemática y **Apple Log** (iPhone 15 Pro+)

### Asistencias del visor
Histograma RGB + luminancia con aviso de recorte, focus peaking, cebra de altas luces,
nivel de horizonte y cuadrículas (tercios, áurea, 4×4, cruz central).

### Modos de captura
- **Foto / Video** con modo **Auto** sencillo o **Pro** con controles manuales.
- **Zoom con un dedo**: desliza hacia arriba sobre el visor para acercar y hacia abajo para alejar (también funciona pellizcar).
- **Larga exposición**: agua sedosa, estelas de luz o quitar gente (mejor con el iPhone apoyado).
- **Doble cámara**: trasera y frontal a la vez (iPhone XS/XR o posterior).
- **Filtros en vivo** en el visor y en el editor: de mejora (Vívido, Vívido cálido, Dramático, HDR, Retrato, Paisaje, Comida, Luminoso, Noche) y estilos de película.
- **Escáner**: documentos (bordes automáticos, varias páginas, filtros, PDF) y objetos (recorte sobre fondo limpio con sombra).

### Galería y editor
- Toca la miniatura para ver tus fotos: **compartir, editar, proteger o eliminar** (iOS pide confirmación y la foto queda 30 días en «Eliminado recientemente»).
- **Editor**: luz, contraste, luces, sombras, saturación, calidez, claridad, nitidez, viñeta, grano; filtros con intensidad; recorte con proporciones, giro, volteo y enderezado; borrar objetos (pincel o tocar); retrato con desenfoque ajustable; cambiar o quitar fondo; antes/después; deshacer.
- **Datos confidenciales** (botón *Privado*): detecta en el iPhone textos, números, caras y códigos de identificaciones o pasaportes; tápalos, pixélalos o difumínalos, añade marca de agua y exporta una copia sin ubicación ni datos de cámara.

## Instalar en tu iPhone

Necesitas compilar la app (no está en la App Store). Tres caminos:

### Opción A — Tienes un Mac (la más simple)
1. Instala Xcode desde la App Store y XcodeGen: `brew install xcodegen`
2. En esta carpeta: `xcodegen generate` y abre `ProLens.xcodeproj`
3. En *Signing & Capabilities* elige tu Apple ID (cuenta gratuita sirve) y cambia el bundle id si hace falta
4. Conecta el iPhone, activa **Modo desarrollador** (Ajustes → Privacidad y seguridad) y pulsa ▶︎

Con Apple ID gratuito la app caduca a los 7 días (se reinstala con ▶︎). Con el Apple Developer Program
(99 USD/año) dura 1 año y puedes repartirla por TestFlight.

### Opción B — Solo tienes Windows
1. Sube esta carpeta a un repositorio de GitHub (público = minutos de macOS gratis)
2. El workflow `.github/workflows/build-ios.yml` compila en un Mac de GitHub automáticamente
3. Descarga el artefacto **ProLens-ipa** desde la pestaña *Actions*
4. Instálalo con [Sideloadly](https://sideloadly.io) (Windows) usando tu Apple ID, con el iPhone por USB
5. En el iPhone: Ajustes → General → VPN y gestión de dispositivos → confiar en tu Apple ID, y activa el Modo desarrollador

### Opción C — Servicio en la nube
Codemagic, Bitrise o Xcode Cloud pueden compilar y firmar con tu cuenta de desarrollador y enviar a TestFlight.

## Estructura
```
project.yml                 Proyecto (XcodeGen)
ProLens/App                 Entrada, preferencias, Llavero
ProLens/Camera              AVFoundation: CameraService, captura/guardado, análisis del visor
ProLens/Views               Cámara, galería, editor, escáner, datos confidenciales
ProLens/Editing             Ajustes, recorte, escáner, ocultar datos, Vision/Core Image, relleno
.github/workflows           Compilación en la nube (.ipa sin firmar)
```

## Requisitos
iPhone con iOS 17 o superior. ProRAW: iPhone 12 Pro+. 48 MP: iPhone 14 Pro+ / 15+. Apple Log: iPhone 15 Pro+.
El control manual (ISO/obturador/WB/enfoque) funciona en cualquier iPhone compatible con iOS 17.
