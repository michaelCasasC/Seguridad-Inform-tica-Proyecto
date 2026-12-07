"""Pruebas del detector de DNS spoofing.

Construye paquetes DNS con Scapy (sin red real) y comprueba que el detector
solo alerta cuando un mismo dominio recibe respuestas contradictorias dentro
de la ventana de tiempo.

    python -m pytest tests/test_dns_detector.py
"""

import os
import sys

import pytest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))

scapy = pytest.importorskip("scapy.all")
from scapy.all import DNS, DNSQR, DNSRR, IP, UDP  # noqa: E402

from detectores.dns_detector import DetectorDNS  # noqa: E402


def respuesta_dns(dominio, ip_respuesta, ip_servidor="192.168.56.1"):
    """Crea una respuesta DNS (qr=1) para un dominio."""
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
    """Crea una consulta DNS (qr=0); no debe generar alertas."""
    return (
        IP(src="192.168.56.10", dst="192.168.56.1")
        / UDP(sport=33333, dport=53)
        / DNS(qr=0, qd=DNSQR(qname=dominio))
    )


@pytest.fixture
def detector():
    alertas = []
    det = DetectorDNS(callback_alerta=alertas.append)
    return det, alertas


def test_respuesta_legitima_no_alerta(detector):
    det, alertas = detector
    det.procesar(respuesta_dns("example.test.", "192.168.56.1"))
    assert alertas == []


def test_respuestas_contradictorias_generan_alerta(detector):
    det, alertas = detector
    det.procesar(respuesta_dns("example.test.", "192.168.56.1"))
    det.procesar(respuesta_dns("example.test.", "192.168.56.20", ip_servidor="192.168.56.20"))
    assert len(alertas) == 1

    alerta = alertas[0]
    assert alerta.tipo == "DNS_SPOOFING"
    assert alerta.riesgo >= 50
    assert "example.test." in alerta.detalle


def test_misma_respuesta_repetida_no_alerta(detector):
    det, alertas = detector
    det.procesar(respuesta_dns("example.test.", "192.168.56.1"))
    det.procesar(respuesta_dns("example.test.", "192.168.56.1"))
    assert alertas == []


def test_consultas_se_ignoran(detector):
    det, alertas = detector
    det.procesar(consulta_dns("example.test."))
    det.procesar(consulta_dns("example.test."))
    assert alertas == []


def test_dominios_distintos_no_se_mezclan(detector):
    det, alertas = detector
    det.procesar(respuesta_dns("example.test.", "192.168.56.1"))
    det.procesar(respuesta_dns("otro.test.", "192.168.56.99"))
    assert alertas == []


def test_fuera_de_ventana_no_alerta(detector, monkeypatch):
    det, alertas = detector
    import detectores.dns_detector as modulo

    reloj = {"t": 1000.0}
    monkeypatch.setattr(modulo.time, "time", lambda: reloj["t"])

    det.procesar(respuesta_dns("example.test.", "192.168.56.1"))
    reloj["t"] += det.ventana_segundos + 1  # la primera respuesta ya expiró
    det.procesar(respuesta_dns("example.test.", "192.168.56.20"))
    assert alertas == []


def test_alerta_serializa_a_json(detector):
    det, alertas = detector
    det.procesar(respuesta_dns("example.test.", "192.168.56.1"))
    det.procesar(respuesta_dns("example.test.", "192.168.56.20"))
    datos = alertas[0].to_dict()
    assert datos["tipo"] == "DNS_SPOOFING"
    assert 0 <= datos["riesgo"] <= 100
