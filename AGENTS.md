# AGENTS.md · MultiScreenDock

Aplicación nativa macOS (`Swift/AppKit`, licencia MIT, Mac App Store + Apple Notarized) que mantiene una copia en vivo del Dock en todos los monitores conectados. La versión Windows reside en su propio repositorio (`MultiScreenDock-Windows`).

Políticas globales: `/Users/fernando/AGENTS.md`.

## Estructura clave

- `Sources/`: código fuente Swift/AppKit de la aplicación.
- `Tests/`: pruebas ejecutables (`run_tests.sh`, `run_tests.swift`).
- `build.sh`: compilación y empaquetado de `MultiScreenDock.app` (admite `--mas` para build de Mac App Store).
- `packaging/` y `docs/`: scripts de empaquetado y documentación.
- `SECURITY.md`: directrices y política de seguridad del proyecto.

## Comandos

```bash
bash Tests/run_tests.sh
```

Compilación local (genera `MultiScreenDock.app`):

```bash
./build.sh
./build.sh --mas
```

## Guardrails del repositorio

- **No commitear bundles temporales ni secretos:** nunca añadas a Git copias locales (`MultiScreenDock *.app`), certificados, perfiles de aprovisionamiento ni credenciales de notarización de Apple.
- **Seguridad y permisos mínimos:** respeta `SECURITY.md`, los permisos mínimos de macOS (Accessibility) y la compatibilidad con App Sandbox en el modo `--mas`.
- **Cambio mínimo:** no alteres flujos de firma, notarización o publicación en Mac App Store / GitHub Releases sin confirmación expresa de Fernando.
