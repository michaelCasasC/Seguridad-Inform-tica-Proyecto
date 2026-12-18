"""Genera dos alertas sintéticas para mostrar el flujo hasta el dashboard.

No captura ni transmite tráfico. Las alertas quedan guardadas en SQLite;
bórralas antes de recopilar métricas de pruebas reales.
"""

import os

# Esta demo nunca debe modificar firewall ni la tabla ARP del sistema.
os.environ["MITM_MITIGACION_AUTOMATICA"] = "0"

from scapy.all import ARP, DNS, DNSQR, DNSRR, IP, UDP  # noqa: E402

from detectores.arp_detector import DetectorARP  # noqa: E402
from detectores.dns_detector import DetectorDNS  # noqa: E402
from mitigacion.motor import manejar_alerta  # noqa: E402


IP_VICTIMA = "192.168.56.10"
MAC_VICTIMA = "08:00:27:aa:bb:10"
IP_GATEWAY = "192.168.56.1"
MAC_GATEWAY = "08:00:27:aa:bb:01"
MAC_SOSPECHOSA = "08:00:27:aa:bb:20"
IP_SOSPECHOSA = "192.168.56.20"


def registrar_demo(alerta):
    alerta.detalle = "DEMO SIMULADA; no proviene de tráfico de red. " + alerta.detalle
    print("[DEMO]", alerta.to_json())
    manejar_alerta(alerta)


def demo_arp():
    detector = DetectorARP(
        ip_gateway=IP_GATEWAY,
        mac_gateway_conocida=MAC_GATEWAY,
        callback_alerta=registrar_demo,
    )
    # Paquetes construidos en memoria y entregados al detector; no se envían.
    detector.procesar(
        ARP(
            op=1,
            psrc=IP_VICTIMA,
            hwsrc=MAC_VICTIMA,
            pdst=IP_GATEWAY,
            hwdst="00:00:00:00:00:00",
        )
    )
    detector.procesar(
        ARP(
            op=2,
            psrc=IP_GATEWAY,
            hwsrc=MAC_SOSPECHOSA,
            pdst=IP_VICTIMA,
            hwdst=MAC_VICTIMA,
        )
    )


def demo_dns():
    detector = DetectorDNS(callback_alerta=registrar_demo)
    for ip_servidor, ip_respuesta in (
        (IP_GATEWAY, "192.168.56.30"),
        (IP_SOSPECHOSA, "192.168.56.99"),
    ):
        paquete = (
            IP(src=ip_servidor, dst=IP_VICTIMA)
            / UDP(sport=53, dport=33333)
            / DNS(
                qr=1,
                qd=DNSQR(qname="demo-proyecto.test."),
                an=DNSRR(
                    rrname="demo-proyecto.test.",
                    type="A",
                    rdata=ip_respuesta,
                ),
            )
        )
        detector.procesar(paquete)


def main():
    print("DEMO: se simulan entradas ARP y DNS; no se transmite tráfico.")
    demo_arp()
    demo_dns()
    print("Demo terminada. Revisa el dashboard; elimina estas filas antes de medir.")


if __name__ == "__main__":
    main()
