"""Captura paquetes ARP y DNS y los distribuye a sus detectores."""

from scapy.all import ARP, DNS, sniff


FILTRO_CAPTURA = "arp or port 53"


def iniciar_captura(interfaz, callback_arp, callback_dns):
    """Escucha ARP y DNS en *interfaz* y llama al callback correspondiente.

    La función bloquea hasta que se interrumpa la captura. En Linux, Scapy
    normalmente necesita permisos elevados para abrir la interfaz.
    """
    if not interfaz:
        raise ValueError("Debes indicar el nombre de la interfaz de red")
    if not callable(callback_arp) or not callable(callback_dns):
        raise TypeError("Los callbacks ARP y DNS deben ser funciones")

    def manejar_paquete(paquete):
        if paquete.haslayer(ARP):
            callback_arp(paquete)
        if paquete.haslayer(DNS):
            callback_dns(paquete)

    print(f"[Sensor] Escuchando ARP y DNS en {interfaz} (Ctrl+C para detener)")
    sniff(
        iface=interfaz,
        filter=FILTRO_CAPTURA,
        prn=manejar_paquete,
        store=False,
    )
