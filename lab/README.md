# Laboratorio MITM

> Infraestructura virtual automatizada, modular y reproducible para experimentación en ciberseguridad.

## <img src="https://cdn.jsdelivr.net/npm/lucide-static@0.468.0/icons/target.svg" width="20"> Objetivo

Implementar un laboratorio privado para la validación de mecanismos de detección y mitigación de ataques ARP Spoofing y DNS Spoofing.

La infraestructura se administra mediante código y permite reproducir el entorno experimental desde el repositorio.

## <img src="https://cdn.jsdelivr.net/npm/lucide-static@0.468.0/icons/layers.svg" width="20"> Tecnologías

- **Vagrant:** automatización de infraestructura virtual.
- **VirtualBox:** virtualización de sistemas operativos.
- **PowerShell 7:** orquestación del pipeline.
- **Bash:** aprovisionamiento de máquinas virtuales.
- **YAML:** configuración centralizada.
- **Ubuntu:** servidor DNS y máquina víctima.
- **Kali Linux:** entorno de experimentación.
- **Scapy:** análisis de paquetes.
- **Dnsmasq:** servidor DNS local.
- **Nftables:** aislamiento mediante reglas de firewall.
- **Git:** versionamiento de infraestructura.

## <img src="https://cdn.jsdelivr.net/npm/lucide-static@0.468.0/icons/network.svg" width="20"> Topología

```mermaid
flowchart TB
    HOST["Windows"]
    VAGRANT["Vagrant"]
    VBOX["VirtualBox"]

    HOST --> VAGRANT
    VAGRANT --> VBOX

    subgraph LAB["Laboratorio MITM"]
        GW["Gateway<br/>Ubuntu<br/>192.168.56.1"]
        VIC["Victim<br/>Ubuntu<br/>192.168.56.10"]
        ATT["Attacker<br/>Kali Linux<br/>192.168.56.20"]

        NET["Red interna<br/>192.168.56.0/24"]

        GW --- NET
        VIC --- NET
        ATT --- NET
    end

    VBOX --> GW
    VBOX --> VIC
    VBOX --> ATT

    classDef host fill:#1e293b,color:#ffffff,stroke:#475569
    classDef gateway fill:#1d4ed8,color:#ffffff,stroke:#60a5fa
    classDef victim fill:#047857,color:#ffffff,stroke:#34d399
    classDef attacker fill:#991b1b,color:#ffffff,stroke:#f87171
    classDef network fill:#334155,color:#ffffff,stroke:#94a3b8

    class HOST,VAGRANT,VBOX host
    class GW gateway
    class VIC victim
    class ATT attacker
    class NET network
```

## <img src="https://cdn.jsdelivr.net/npm/lucide-static@0.468.0/icons/server.svg" width="20"> Máquinas virtuales

**Gateway**

- Ubuntu 22.04
- IP: `192.168.56.1`
- RAM: 512 MB
- CPU: 1 vCPU
- Servicio DNS local

**Victim**

- Ubuntu 22.04
- IP: `192.168.56.10`
- RAM: 1024 MB
- CPU: 1 vCPU
- Python y Scapy

**Attacker**

- Kali Linux
- IP: `192.168.56.20`
- RAM: 2048 MB
- CPU: 2 vCPU
- Herramientas de experimentación

**Recursos totales:** 3584 MB de RAM y 4 vCPU.

## <img src="https://cdn.jsdelivr.net/npm/lucide-static@0.468.0/icons/shield.svg" width="20"> Aislamiento

Cada máquina dispone de dos adaptadores virtuales.

- NAT para aprovisionamiento y administración SSH.
- Red interna para comunicación experimental.

Durante el aprovisionamiento se utiliza NAT para descargar dependencias.
Posteriormente se aplican reglas de firewall para restringir el tráfico
externo IPv4 e IPv6 y conservar la administración SSH.

```mermaid
flowchart LR
    NAT["Adaptador NAT"]
    FW["Nftables"]
    EXT["Red externa"]
    SSH["Administración SSH"]
    VM["Máquina virtual"]
    LAN["Red interna"]

    VM --> NAT
    NAT --> FW
    FW -->|Permitido| SSH
    FW -.->|Bloqueado| EXT
    VM <--> LAN

    classDef allowed fill:#047857,color:#ffffff,stroke:#34d399
    classDef blocked fill:#991b1b,color:#ffffff,stroke:#f87171
    classDef neutral fill:#334155,color:#ffffff,stroke:#94a3b8

    class SSH,LAN allowed
    class EXT blocked
    class NAT,FW,VM neutral
```

El aislamiento se implementa dentro de las máquinas virtuales.
No constituye aislamiento absoluto a nivel del hipervisor.

## <img src="https://cdn.jsdelivr.net/npm/lucide-static@0.468.0/icons/workflow.svg" width="20"> Pipeline

El bootstrap coordina las etapas de infraestructura mediante una ejecución
secuencial, automatizada y no interactiva.

```mermaid
flowchart TD
    A["01 Preflight"] --> B["02 Deploy"]
    B --> C["03 Provision"]
    C --> D["04 Configure"]
    D --> E["05 Isolate"]
    E --> F["06 Validate"]
    F --> G["07 Snapshot"]
    G --> H["Laboratorio preparado"]

    classDef completed fill:#047857,color:#ffffff,stroke:#34d399
    classDef current fill:#92400e,color:#ffffff,stroke:#fbbf24
    classDef pending fill:#334155,color:#ffffff,stroke:#94a3b8

    class A,B,C,D completed
    class E,F current
    class G,H pending
```

**01 Preflight**

Verifica dependencias, recursos disponibles y configuración de infraestructura.

**02 Deploy**

Crea las máquinas inexistentes e inicia las máquinas apagadas.
Reutiliza las máquinas que ya se encuentran ejecutándose.

**03 Provision**

Comprueba e instala las dependencias necesarias de cada sistema operativo.

**04 Configure**

Configura la red interna de Kali y recupera el servidor DNS local cuando
detecta fallos de funcionamiento.

**05 Isolate**

Aplica restricciones de conectividad externa mediante Nftables.

**06 Validate**

Comprueba el estado de las máquinas, las direcciones IP, la conectividad
y los servicios del laboratorio.

**07 Snapshot**

Prevé la creación de puntos de restauración para conservar el estado
inicial validado.

## <img src="https://cdn.jsdelivr.net/npm/lucide-static@0.468.0/icons/folder-tree.svg" width="20"> Estructura

```text
lab/
├── bootstrap.ps1
├── Vagrantfile
├── README.md
├── config/
│   └── network.yaml
├── pipeline/
│   ├── common.ps1
│   ├── 01-preflight.ps1
│   ├── 02-deploy.ps1
│   ├── 03-provision.ps1
│   ├── 04-configure.ps1
│   ├── 05-isolate.ps1
│   ├── 06-validate.ps1
│   └── 07-snapshot.ps1
├── provisioning/
│   ├── gateway.sh
│   ├── victim.sh
│   └── attacker.sh
└── evidence/
    ├── arp/
    └── dns/
```

- **bootstrap.ps1:** punto de entrada y orquestación.
- **Vagrantfile:** definición de infraestructura virtual.
- **config:** parámetros de infraestructura.
- **pipeline:** etapas independientes de automatización.
- **provisioning:** instalación de dependencias.
- **evidence:** evidencias experimentales.

## <img src="https://cdn.jsdelivr.net/npm/lucide-static@0.468.0/icons/package.svg" width="20"> Requisitos

- Windows con virtualización habilitada.
- PowerShell 7.
- Git.
- Vagrant.
- VirtualBox.
- Conexión a Internet durante el aprovisionamiento.
- Memoria y almacenamiento suficientes.

Instalación de dependencias en Windows:

```powershell
winget install Oracle.VirtualBox
winget install Hashicorp.Vagrant
```

Versiones utilizadas durante el desarrollo:

- Vagrant 2.4.9
- VirtualBox 7.2.22
- Ubuntu Box 20241002.0.0
- Kali Box 2026.2.0

## <img src="https://cdn.jsdelivr.net/npm/lucide-static@0.468.0/icons/rocket.svg" width="20"> Despliegue

Desde la raíz del repositorio:

```powershell
cd lab
.\bootstrap.ps1
```

Las máquinas virtuales se ejecutan en modo Headless sin necesidad
de abrir la interfaz gráfica de VirtualBox.

## <img src="https://cdn.jsdelivr.net/npm/lucide-static@0.468.0/icons/terminal.svg" width="20"> Administración

Consultar estado:

```powershell
vagrant status
```

Acceder a las máquinas:

```powershell
vagrant ssh gateway
vagrant ssh victim
vagrant ssh attacker
```

Apagar el laboratorio:

```powershell
vagrant halt
```

Reanudar las máquinas:

```powershell
vagrant up --no-provision
```

Eliminar las máquinas y sus datos locales:

```powershell
vagrant destroy
```

## <img src="https://cdn.jsdelivr.net/npm/lucide-static@0.468.0/icons/globe.svg" width="20"> DNS

El servidor DNS local utiliza Dnsmasq y escucha en `192.168.56.1`.

Dominio experimental:

```text
example.test
```

Validar resolución:

```powershell
vagrant ssh victim -c "dig @192.168.56.1 example.test +short"
```

Respuesta esperada:

```text
192.168.56.1
```

## <img src="https://cdn.jsdelivr.net/npm/lucide-static@0.468.0/icons/camera.svg" width="20"> Restauración

Vagrant permite administrar puntos de restauración mediante VirtualBox.

Consultar snapshots:

```powershell
vagrant snapshot list
```

Crear un snapshot:

```powershell
vagrant snapshot save victim clean
```

Restaurar un snapshot existente:

```powershell
vagrant snapshot restore victim clean --no-provision
```

La creación automática de snapshots se encuentra pendiente de implementación.

## <img src="https://cdn.jsdelivr.net/npm/lucide-static@0.468.0/icons/refresh-cw.svg" width="20"> Principios

- Infraestructura como Código.
- Reproducibilidad.
- Idempotencia.
- Autorrecuperación no destructiva.
- Modularidad.
- Separación de responsabilidades.
- Validación de estado real.
- Automatización secuencial.
- Versionamiento mediante Git.

## <img src="https://cdn.jsdelivr.net/npm/lucide-static@0.468.0/icons/activity.svg" width="20"> Estado

- [x] Verificación de dependencias.
- [x] Creación automatizada de máquinas.
- [x] Aprovisionamiento de dependencias.
- [x] Recuperación de autenticación SSH.
- [x] Configuración de red interna.
- [x] Configuración del servidor DNS.
- [x] Verificación de idempotencia básica.
- [x] Implementación de reglas de aislamiento.
- [ ] Validación integral del aislamiento.
- [ ] Creación automática de snapshots.
- [ ] Pruebas de reproducibilidad desde cero.
- [ ] Evidencias experimentales.
- [ ] Optimización del rendimiento.

Las pruebas de seguridad deben permanecer deshabilitadas hasta completar
la validación integral del aislamiento.

## <img src="https://cdn.jsdelivr.net/npm/lucide-static@0.468.0/icons/book-open.svg" width="20"> Referencias

- [Vagrant](https://developer.hashicorp.com/vagrant/docs)
- [VirtualBox](https://www.virtualbox.org/manual/)
- [PowerShell](https://learn.microsoft.com/powershell/)
- [Kali Linux](https://www.kali.org/docs/)
- [Scapy](https://scapy.readthedocs.io/)
- [Nftables](https://wiki.nftables.org/)

