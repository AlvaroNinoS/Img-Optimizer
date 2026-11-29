<p align="center">
  <img src="Icon/AppIcon.png" width="160" alt="Img–Optimizer icon">
</p>

<h1 align="center">Img–Optimizer</h1>

<p align="center">
  Make your images much lighter in one click, right from your Mac.<br>
  <a href="#español">Leer en español</a>
</p>

---

Drop images or folders onto the window (or onto the Dock icon), or right-click them in Finder. Img–Optimizer saves optimized copies in an **Optimized** folder next to the originals, and never touches your original files.

## Features

- **Formats:** PNG, JPG, HEIC and AVIF in. Keep the same format or convert to **WebP**, **AVIF** or **HEIC** (AVIF and HEIC output only appear if your macOS version can create them).
- **Resize:** limit the longest side (1920, 2560 or 3840 px) or scale by a percentage. This is what saves the most weight.
- **Smart compression:** JPG at 80% quality without metadata; PNG reduced to a 256-color palette only when the result still looks the same (transparency is kept).
- **Finder Quick Action:** right-click images or folders and choose **Optimize with Img–Optimizer**.
- **English and Spanish**, following your Mac's language.
- Everything runs on your Mac. No uploads, no account.

Example: 26 photos (109 MB) limited to 2560 px became 28 MB as JPG and 10.7 MB as WebP.

## Requirements

- A Mac with Apple Silicon (M1 or later)
- macOS 14 Sonoma or later

## Install

1. Download `Img-Optimizer-1.2.zip` from the [latest release](../../releases/latest) and unzip it.
2. Drag **Img–Optimizer.app** to your **Applications** folder.
3. Open it. The app is not notarized by Apple yet, so macOS will block it the first time: go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
4. Optional, for the right-click option: double-click **Optimize with Img–Optimizer.workflow** and choose **Install**. Then turn it on in **System Settings → General → Login Items & Extensions → Finder (ⓘ)**.

## Build from source

Requires the Xcode Command Line Tools (`xcode-select --install`). The first build downloads and compiles [libwebp](https://chromium.googlesource.com/webm/libwebp) 1.6.0 (checksum-verified).

```bash
./build.sh            # builds build/Img–Optimizer.app
./build.sh --install  # also copies it to /Applications and installs the Quick Action
```

libwebp is linked statically, so the app has no external dependencies.

## Contributing

Issues and pull requests are welcome.

## License

Img–Optimizer is open source under the [MIT License](LICENSE). It includes [libwebp](https://chromium.googlesource.com/webm/libwebp) (BSD-3-Clause, © Google Inc.); its license is bundled inside the app in `Contents/Resources/Licenses`.

---

## Español

Arrastra imágenes o carpetas a la ventana (o al ícono del Dock), o haz clic derecho sobre ellas en Finder. Img–Optimizer guarda copias optimizadas en una carpeta **Optimizadas** junto a los originales, y nunca toca tus archivos originales.

### Funciones

- **Formatos:** admite PNG, JPG, HEIC y AVIF. Mantiene el formato o convierte a **WebP**, **AVIF** o **HEIC** (AVIF y HEIC solo aparecen si tu versión de macOS puede crearlos).
- **Redimensionar:** limita el lado mayor (1920, 2560 o 3840 px) o reduce por porcentaje. Es lo que más peso ahorra.
- **Compresión inteligente:** JPG al 80 % de calidad sin metadatos; PNG reducido a una paleta de 256 colores solo si el resultado se ve igual (conserva la transparencia).
- **Acción rápida de Finder:** clic derecho sobre imágenes o carpetas y elige **Optimizar con Img–Optimizer**.
- **Inglés y español**, según el idioma de tu Mac.
- Todo ocurre en tu Mac. Sin subir nada, sin cuentas.

Ejemplo: 26 fotos (109 MB) limitadas a 2560 px quedaron en 28 MB como JPG y en 10,7 MB como WebP.

### Requisitos

- Mac con Apple Silicon (M1 o posterior)
- macOS 14 Sonoma o posterior

### Instalación

1. Descarga `Img-Optimizer-1.2.zip` de la [última versión](../../releases/latest) y descomprímelo.
2. Arrastra **Img–Optimizer.app** a tu carpeta **Aplicaciones**.
3. Ábrela. La app todavía no está certificada por Apple, así que macOS la bloqueará la primera vez: ve a **Ajustes del Sistema → Privacidad y seguridad**, baja y pulsa **Abrir igualmente**.
4. Opcional, para el clic derecho: haz doble clic en **Optimize with Img–Optimizer.workflow** y elige **Instalar**. Después actívala en **Ajustes del Sistema → General → Inicio de sesión y extensiones → Finder (ⓘ)**.

### Compilar desde el código

Necesitas las Command Line Tools de Xcode (`xcode-select --install`). La primera compilación descarga y compila [libwebp](https://chromium.googlesource.com/webm/libwebp) 1.6.0 (con verificación de checksum).

```bash
./build.sh            # compila build/Img–Optimizer.app
./build.sh --install  # además la copia a /Applications e instala la Acción rápida
```

libwebp se enlaza de forma estática, así que la app no tiene dependencias externas.

### Contribuir

Los issues y pull requests son bienvenidos.

### Licencia

Img–Optimizer es código abierto con [licencia MIT](LICENSE). Incluye [libwebp](https://chromium.googlesource.com/webm/libwebp) (BSD-3-Clause, © Google Inc.); su licencia va dentro de la app en `Contents/Resources/Licenses`.
