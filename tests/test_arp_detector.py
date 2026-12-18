"""Pruebas unitarias ARP con paquetes sintéticos; no usan la red."""

import unittest
from unittest.mock import patch

from scapy.all import ARP, Ether

from detectores.arp_detector import DetectorARP


IP_VICTIMA = "192.168.56.10"
MAC_VICTIMA = "08:00:27:aa:bb:10"
IP_GATEWAY = "192.168.56.1"
MAC_GATEWAY = "08:00:27:aa:bb:01"
MAC_ATACANTE = "08:00:27:aa:bb:20"


def peticion_arp(ip_consultada, ip_solicitante=IP_VICTIMA, mac_solicitante=MAC_VICTIMA):
    return (
        Ether(src=mac_solicitante, dst="ff:ff:ff:ff:ff:ff")
        / ARP(
            op=1,
            psrc=ip_solicitante,
            hwsrc=mac_solicitante,
            pdst=ip_consultada,
            hwdst="00:00:00:00:00:00",
        )
    )


def respuesta_arp(ip_origen, mac_origen, ip_destino=IP_VICTIMA, mac_destino=MAC_VICTIMA):
    return (
        Ether(src=mac_origen, dst=mac_destino)
        / ARP(
            op=2,
            psrc=ip_origen,
            hwsrc=mac_origen,
            pdst=ip_destino,
            hwdst=mac_destino,
        )
    )


class DetectorARPTests(unittest.TestCase):
    def setUp(self):
        self.alertas = []
        self.detector = DetectorARP(
            ip_gateway=IP_GATEWAY,
            callback_alerta=self.alertas.append,
        )

    def test_paquete_que_no_es_arp_se_ignora(self):
        self.detector.procesar(Ether() / b"datos")
        self.assertEqual(self.alertas, [])

    def test_peticion_arp_se_registra_sin_alertar(self):
        self.detector.procesar(peticion_arp(IP_GATEWAY))
        self.assertEqual(self.alertas, [])
        self.assertIn(IP_GATEWAY, self.detector.solicitudes)

    def test_respuesta_solicitada_no_genera_alerta(self):
        self.detector.procesar(peticion_arp(IP_GATEWAY))
        self.detector.procesar(respuesta_arp(IP_GATEWAY, MAC_GATEWAY))
        self.assertEqual(self.alertas, [])

    def test_cambio_de_mac_del_gateway_genera_alerta_de_riesgo_alto(self):
        detector = DetectorARP(
            ip_gateway=IP_GATEWAY,
            callback_alerta=self.alertas.append,
            mac_gateway_conocida=MAC_GATEWAY,
        )
        detector.procesar(peticion_arp(IP_GATEWAY))
        detector.procesar(respuesta_arp(IP_GATEWAY, MAC_ATACANTE))

        self.assertEqual(len(self.alertas), 1)
        alerta = self.alertas[0]
        self.assertEqual(alerta.tipo, "ARP_SPOOFING")
        self.assertEqual(alerta.ip_victima, IP_GATEWAY)
        self.assertEqual(alerta.mac_atacante, MAC_ATACANTE)
        self.assertEqual(alerta.riesgo, 80)

    def test_respuesta_no_solicitada_que_anuncia_gateway_alerta(self):
        self.detector.procesar(respuesta_arp(IP_GATEWAY, MAC_ATACANTE))
        self.assertEqual(len(self.alertas), 1)
        self.assertEqual(self.alertas[0].riesgo, 50)

    def test_riesgo_se_limita_a_cien(self):
        detector = DetectorARP(
            ip_gateway=IP_GATEWAY,
            callback_alerta=self.alertas.append,
            mac_gateway_conocida=MAC_GATEWAY,
        )
        detector.procesar(respuesta_arp(IP_GATEWAY, MAC_ATACANTE))
        self.assertEqual(self.alertas[0].riesgo, 100)

    def test_alertas_duplicadas_se_suprimen_durante_enfriamiento(self):
        tiempos = [100.0, 101.0, 106.0]
        paquetes = [
            respuesta_arp(IP_GATEWAY, MAC_ATACANTE) for _ in tiempos
        ]
        with patch("detectores.arp_detector.time.time", side_effect=tiempos):
            for paquete in paquetes:
                self.detector.procesar(paquete)
        self.assertEqual(len(self.alertas), 2)

    def test_multiples_ips_de_una_mac_solas_no_superan_umbral(self):
        mac_compartida = "08:00:27:aa:bb:30"
        for ultimo_octeto in range(11, 15):
            ip = f"192.168.56.{ultimo_octeto}"
            self.detector.procesar(peticion_arp(ip))
            self.detector.procesar(respuesta_arp(ip, mac_compartida))
        self.assertEqual(self.alertas, [])


if __name__ == "__main__":
    unittest.main()
