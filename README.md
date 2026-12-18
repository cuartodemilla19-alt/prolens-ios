# ProLens — cámara profesional para iPhone con IA de Claude

App nativa (SwiftUI + AVFoundation, iOS 17+) inspirada en las mejores apps pro de fotografía
(controles tipo Halide / ProCamera / Blackmagic Camera) y un editor con IA conectado a Claude.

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

### IA con Claude
| Función | Qué hace Claude | Qué se hace en el iPhone |
|---|---|---|
| ✨ **Asistente de escena** (botón morado en la cámara) | Mira el visor y recomienda ISO, obturador, EV, Kelvin, formato y composición | Botón «Aplicar» que pone esos valores en el sensor |
| 🪄 **Edición en lenguaje natural** («quita el bote y haz el cielo más dramático») | Interpreta la orden y devuelve un plan: ajustes, fondo y cajas de objetos a borrar | Core Image + Vision + relleno |
| 🧽 **Borrar objetos** | Localiza lo que describes («los cables») | Pincel, tocar sujeto (Vision) y relleno automático |
| 🖼️ **Cambiar fondo** | Elige colores que evoquen lo que describes («atardecer en la playa») | Recorte del sujeto con Vision; fondo transparente, desenfocado, color, degradado u otra foto |
| ⭐ **Crítica fotográfica** | Puntúa la foto, fortalezas, mejoras y una edición sugerida aplicable con un toque | — |

> **Importante:** Claude *entiende* imágenes pero **no genera píxeles**. Por eso la app reparte el trabajo:
> Claude decide *qué* hacer (y *dónde*), y el iPhone lo ejecuta con Vision/Core Image.
> El relleno al borrar objetos es local (algoritmo multiescala): queda muy bien en fondos
> uniformes (cielo, pared, arena, agua) y con objetos pequeños/medianos; en objetos grandes sobre
> texturas complejas puede verse suavizado. `AI/Inpainter.swift` es el punto para conectar un modelo
> generativo (p. ej. LaMa en Core ML) si quieres más calidad.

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

## Configurar Claude
1. Crea una clave en **console.anthropic.com → API Keys** (es una cuenta de la Consola, distinta de claude.ai; el uso se factura ahí)
2. En la app: ⚙️ → *IA · Claude* → pega la clave → *Guardar clave*
3. Elige modelo: **Opus 5.5** (por defecto, mejor calidad), Sonnet 5.5 o Haiku 5.5 (más barato)

La clave se guarda cifrada en el Llavero del iPhone y solo viaja a `api.anthropic.com`.
Cada análisis envía una imagen reducida (≈2–4 k tokens). Si vas a distribuir la app a otras
personas, **no** pongas tu clave dentro de la app: usa un pequeño servidor proxy propio que la guarde.

## Estructura
```
project.yml                 Proyecto (XcodeGen)
ProLens/App                 Entrada, preferencias, Llavero
ProLens/Camera              AVFoundation: CameraService, captura/guardado, análisis del visor
ProLens/Views               Cámara, diales manuales, overlays, ajustes, editor IA
ProLens/AI                  Cliente de Claude, funciones IA, Vision/Core Image, relleno
.github/workflows           Compilación en la nube (.ipa sin firmar)
```

## Requisitos
iPhone con iOS 17 o superior. ProRAW: iPhone 12 Pro+. 48 MP: iPhone 14 Pro+ / 15+. Apple Log: iPhone 15 Pro+.
El control manual (ISO/obturador/WB/enfoque) funciona en cualquier iPhone compatible con iOS 17.
