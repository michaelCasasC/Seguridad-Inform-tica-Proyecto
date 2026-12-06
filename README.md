# Prototipo de detección MITM

Proyecto académico para detectar señales de ARP spoofing y DNS spoofing en el laboratorio privado preparado por el equipo.

## Equipo y entregables

- **Michael:** `sensor/alerta.py`, `sensor/captura.py`, `detectores/arp_detector.py` y la integración final en `main.py`.
- **Jefferson:** configuración documentada del laboratorio en `lab/README.md` y `detectores/dns_detector.py`.
- **Noelia:** base SQLite (`mitigacion/base_datos.py`), acciones defensivas (`mitigacion/acciones.py`), entrada común (`mitigacion/motor.py`) y dashboard (`dashboard/app.py`, `dashboard/templates/index.html`).
- **Lisseth:** plan y resultados de las pruebas, comenzando por `pruebas/plantilla_resultados.csv`, y el informe final.

## Contrato compartido para integrar

Usen la clase `Alerta` de `sensor/alerta.py`; no creen otra estructura JSON. Sus campos son `id`, `timestamp`, `tipo`, `ip_victima`, `mac_atacante`, `riesgo` (entero de 0 a 100) y `detalle`. Los tipos acordados son `ARP_SPOOFING` y `DNS_SPOOFING`. El `id` de `Alerta` se reinicia al iniciar el programa; en SQLite conviene usar una clave interna autogenerada para cada fila y guardar el `id` de alerta en otra columna, para evitar choques entre ejecuciones y conservar el historial.

- Ambos detectores reciben paquetes mediante `procesar(paquete)` y aceptan `callback_alerta` en su constructor (el detector ARP también necesita la IP del gateway).
- El callback común de Noelia se llama `manejar_alerta(alerta)` y recibe el objeto `Alerta`; puede llamar `alerta.to_dict()` para guardar el registro.
- `sensor/captura.py` expone `iniciar_captura(interfaz, callback_arp, callback_dns)`.
- Ejecuten los comandos desde la raíz del proyecto para que las rutas de módulos y la base de datos resuelvan igual.

## Dependencias

Python 3.10 o posterior. El archivo `requirements.txt` incluye Scapy para captura y Flask para el dashboard. SQLite viene con Python.

Windows (PowerShell):

```powershell
py -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r requirements.txt
```

Linux/macOS:

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
```

La captura de paquetes y algunas acciones defensivas del prototipo requieren permisos especiales. Configuren primero la interfaz, las IP y la MAC reales del laboratorio; no ejecuten acciones que cambien la red fuera de las máquinas virtuales privadas del proyecto. Durante desarrollo, mantengan la mitigación automática desactivada hasta comprobar los valores y el comportamiento en el laboratorio.

## Estructura esperada

```text
sensor/       alerta.py, captura.py
detectores/   arp_detector.py, dns_detector.py
 mitigacion/  base_datos.py, acciones.py, motor.py
 dashboard/   app.py, templates/index.html
 lab/         README.md
 pruebas/     plantilla_resultados.csv y evidencias
 docs/        informe
 main.py      integración final
 requirements.txt
```

## Ramas y coordinación

Trabajen en ramas separadas: `michael-sensor`, `jefferson-dns` (incluye su documentación del laboratorio), `noelia-mitigacion` y `lisseth-pruebas`. Antes de cambiar nombres de archivos, funciones o campos, avisen al grupo. Cada persona comparte sus cambios para revisión antes de integrarlos; si aparece un conflicto, consulten a quien escribió el cambio.

## Pruebas

Jefferson documenta el laboratorio privado en `lab/README.md`. Lisseth usa la plantilla CSV para registrar los escenarios y repeticiones indicados en sus instrucciones. Las pruebas con tráfico de ataque y cualquier cambio de firewall o tabla ARP se hacen únicamente en ese laboratorio aislado. El comando final para iniciar todos los módulos se documentará aquí cuando estén integrados.

