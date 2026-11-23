# Cauce Stream

Instrucciones de proyecto para el agente (Mistral Vibe):

- El contexto del proyecto vive en `contexto.md` (raíz del repositorio). Leerlo
  al inicio de cada tarea y tenerlo en cuenta antes de proponer o realizar
  cualquier cambio.
- Los cambios de código se editan en esta carpeta sincronizada; la ejecución
  (Docker, pip, pytest, uvicorn, alembic) se hace en el servidor Windows por
  SSH, no en la máquina de edición.
- el frontend esta sincronizado, pero se ejecuta en el PC de desarrollo y no en el servidor

Preferencias de release (definidas por el usuario):

- NO generar `.zip` ni comprimidos de release: el usuario los crea él
  mismo si los necesita.
- Los releases viven en `dist/` (raíz del repositorio): una carpeta
  `dist/frontend/` para la app de administración y una carpeta
  `dist/client/<plataforma>/` (p. ej. `windows`, `android`, `linux`)
  para cada plataforma del cliente reproductor. Copiar ahí las
  salidas del build, sin comprimir.