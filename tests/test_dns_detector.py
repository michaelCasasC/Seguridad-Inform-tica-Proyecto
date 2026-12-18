"""Pruebas unitarias DNS con paquetes sintéticos; no usan la red."""

import unittest
from unittest.mock import patch

from scapy.all import DNS, DNSQR, DNSRR, IP, UDP

from detectores.dns_detector import DetectorDNS


def respuesta_dns(dominio, ip_respuesta, ip_servidor="192.168.56.1"):
    return (
        IP(src=ip_servidor, dst="192.168.56.10")
        / UDP(sport=53, dport=33333)
        / DNS(
            qr=1,
            qd=DNSQR(qname=dominio),
            an=DNSRR(rrname=dominio, type="A", rdata=ip_respuesta),
        )
    )


def consulta_dns(dominio):
    return (
        IP(src="192.168.56.10", dst="192.168.56.1")
        / UDP(sport=33333, dport=53)
        / DNS(qr=0, qd=DNSQR(qname=dominio))
    )


class DetectorDNSTests(unittest.TestCase):
    def setUp(self):
        self.alertas = []
        self.detector = DetectorDNS(callback_alerta=self.alertas.append)

    def test_primera_respuesta_no_genera_alerta(self):
        self.detector.procesar(respuesta_dns("example.test.", "192.168.56.1"))
        self.assertEqual(self.alertas, [])

    def test_respuestas_contradictorias_generan_alerta(self):
        self.detector.procesar(respuesta_dns("example.test.", "192.168.56.1"))
        self.detector.procesar(
            respuesta_dns(
                "example.test.", "192.168.56.20", ip_servidor="192.168.56.20"
            )
        )

        self.assertEqual(len(self.alertas), 1)
        alerta = self.alertas[0]
        self.assertEqual(alerta.tipo, "DNS_SPOOFING")
        self.assertEqual(alerta.riesgo, 70)
        self.assertIn("example.test.", alerta.detalle)

    def test_respuesta_igual_repetida_no_genera_alerta(self):
        for _ in range(2):
            self.detector.procesar(
                respuesta_dns("example.test.", "192.168.56.1")
            )
        self.assertEqual(self.alertas, [])

    def test_consultas_no_generan_alertas(self):
        self.detector.procesar(consulta_dns("example.test."))
        self.assertEqual(self.alertas, [])

    def test_dominios_distintos_no_se_mezclan(self):
        self.detector.procesar(respuesta_dns("example.test.", "192.168.56.1"))
        self.detector.procesar(respuesta_dns("otro.test.", "192.168.56.99"))
        self.assertEqual(self.alertas, [])

    def test_respuesta_fuera_de_ventana_no_genera_alerta(self):
        primera = respuesta_dns("example.test.", "192.168.56.1")
        segunda = respuesta_dns("example.test.", "192.168.56.20")
        with patch(
            "detectores.dns_detector.time.time", side_effect=[1000.0, 1004.0]
        ):
            self.detector.procesar(primera)
            self.detector.procesar(segunda)
        self.assertEqual(self.alertas, [])

    def test_alerta_tiene_formato_comun(self):
        self.detector.procesar(respuesta_dns("example.test.", "192.168.56.1"))
        self.detector.procesar(respuesta_dns("example.test.", "192.168.56.20"))

        datos = self.alertas[0].to_dict()
        self.assertEqual(
            set(datos),
            {
                "id", "timestamp", "tipo", "ip_victima", "mac_atacante",
                "riesgo", "detalle",
            },
        )
        self.assertEqual(datos["tipo"], "DNS_SPOOFING")
        self.assertGreaterEqual(datos["riesgo"], 0)
        self.assertLessEqual(datos["riesgo"], 100)


if __name__ == "__main__":
    unittest.main()
