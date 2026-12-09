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
- Importen el callback con `from mitigacion.motor import manejar_alerta` y pásenlo como `callback_alerta` a ambos detectores. Recibe un objeto `Alerta` y devuelve el ID interno del registro en SQLite.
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

### Iniciar detección en la víctima

Desde el host, consulten la MAC legítima de la interfaz interna del gateway:

```powershell
cd lab
vagrant ssh gateway -c "cat /sys/class/net/enp0s8/address"
```

Copien ese valor y, desde la raíz del proyecto dentro de la VM víctima, inicien:

```bash
sudo .venv/bin/python main.py --interfaz enp0s8 --ip-gateway 192.168.56.1 --mac-gateway "aa:bb:cc:dd:ee:ff"
```

Reemplacen la MAC de ejemplo por la que devolvió el comando de Vagrant. La MAC conocida permite que el detector identifique una suplantación desde que comienza la captura. Sin ella, el detector aprende las asociaciones al observar tráfico; además, una respuesta ARP no solicitada que anuncie al gateway se considera sospechosa. El sensor escucha en la interfaz de la red interna (`enp0s8` en el laboratorio documentado).

### Configuración de la mitigación

`manejar_alerta(alerta)` registra todas las alertas en SQLite. En la VM Linux, `MITM_MITIGACION_AUTOMATICA=1` habilita las acciones para alertas `ARP_SPOOFING` con riesgo de 70 o más. Configuren `MITM_INTERFAZ` con la interfaz de la VM víctima, `MITM_IP_GATEWAY` con la IPv4 del gateway y `MITM_MAC_GATEWAY` con su MAC legítima. El proceso necesita permisos para ejecutar `ip neigh` e `iptables` en la VM.

La alerta queda marcada como mitigada cuando se fija la entrada ARP del gateway y se verifica o agrega la regla de entrada para la MAC reportada. Si falla una acción, el motor registra el error y conserva la alerta pendiente. Las alertas DNS se guardan para revisión.

### Dashboard local

Ejecuten `python -m dashboard.app` desde la raíz del proyecto con el entorno virtual activo y abran [el panel local](http://127.0.0.1:5000/). El panel consulta las últimas 100 alertas de la misma base SQLite cada dos segundos.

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

Jefferson documenta el laboratorio privado en `lab/README.md`. Lisseth usa la plantilla CSV para registrar los escenarios y repeticiones indicados en sus instrucciones. Las pruebas con tráfico de ataque y cualquier cambio de firewall o tabla ARP se hacen únicamente en ese laboratorio aislado. `main.py` inicia la captura y conecta los dos detectores con el motor de alertas; el dashboard se inicia aparte con el comando indicado arriba.


## Infraestructura como Código

> Entorno virtualizado, automatizado y reproducible mediante Vagrant y VirtualBox.

### <img src="https://cdn.jsdelivr.net/npm/lucide-static@latest/icons/layers.svg" width="18"> Arquitectura

- Vagrant para la gestión de máquinas virtuales.
- VirtualBox como hipervisor.
- YAML para la configuración centralizada.
- Bash para el aprovisionamiento automatizado.
- Git para el versionamiento de infraestructura.

### <img src="https://cdn.jsdelivr.net/npm/lucide-static@latest/icons/zap.svg" width="18"> Automatización

Vagrant automatiza la importación de imágenes, creación de máquinas
virtuales, asignación de recursos, configuración de red, conexiones SSH
e instalación de dependencias.

El laboratorio opera en modo **Headless**, sin necesidad de utilizar
la interfaz gráfica de VirtualBox.

### <img src="https://cdn.jsdelivr.net/npm/lucide-static@latest/icons/terminal.svg" width="18"> Despliegue

```bash
vagrant up
vagrant status
```

### <img src="https://cdn.jsdelivr.net/npm/lucide-static@latest/icons/server.svg" width="18"> Acceso

```bash
vagrant ssh gateway
vagrant ssh victim
vagrant ssh attacker
```

### <img src="https://cdn.jsdelivr.net/npm/lucide-static@latest/icons/settings.svg" width="18"> Administración

```bash
vagrant validate
vagrant provision
vagrant reload
vagrant halt
vagrant destroy
```

### <img src="https://cdn.jsdelivr.net/npm/lucide-static@latest/icons/shield.svg" width="18"> Principios

- Infraestructura versionada.
- Entornos reproducibles.
- Aprovisionamiento automatizado.
- Administración mediante CLI.
- Red experimental privada.
- Independencia de la interfaz gráfica.

