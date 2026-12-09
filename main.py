"""Punto de entrada para la captura y detección del prototipo."""

import argparse
import os

from detectores.arp_detector import DetectorARP
from detectores.dns_detector import DetectorDNS
from mitigacion.motor import manejar_alerta
from sensor.captura import iniciar_captura


def crear_argumentos():
    parser = argparse.ArgumentParser(
        description="Detecta señales ARP y DNS en la interfaz del laboratorio."
    )
    parser.add_argument(
        "--interfaz",
        default=os.getenv("MITM_INTERFAZ", "enp0s8"),
        help="interfaz que conecta con la red privada del laboratorio",
    )
    parser.add_argument(
        "--ip-gateway",
        default=os.getenv("MITM_IP_GATEWAY", "192.168.56.1"),
        help="IPv4 legítima del gateway del laboratorio",
    )
    parser.add_argument(
        "--mac-gateway",
        default=os.getenv("MITM_MAC_GATEWAY"),
        help="MAC legítima del gateway para comparar desde el inicio",
    )
    return parser


def main():
    args = crear_argumentos().parse_args()
    detector_arp = DetectorARP(
        ip_gateway=args.ip_gateway,
        callback_alerta=manejar_alerta,
        mac_gateway_conocida=args.mac_gateway,
    )
    detector_dns = DetectorDNS(callback_alerta=manejar_alerta)

    try:
        iniciar_captura(
            interfaz=args.interfaz,
            callback_arp=detector_arp.procesar,
            callback_dns=detector_dns.procesar,
        )
    except KeyboardInterrupt:
        print("\n[Sensor] Captura detenida.")


if __name__ == "__main__":
    main()
