# detectores/dns_detector.py
"""Detector de DNS spoofing.

Analiza respuestas DNS y levanta una alerta cuando, para un mismo dominio,
llegan respuestas contradictorias dentro de una ventana corta de tiempo.
Esa es la señal típica del envenenamiento de DNS: el servidor legítimo y el
atacante responden la misma pregunta con direcciones distintas.
"""

import os
import sys
import time
from collections import defaultdict

from scapy.all import DNS, DNSQR, DNSRR, Ether, IP

# Permite importar la clase Alerta compartida tanto si se ejecuta desde la raíz
# del proyecto como si se ejecuta desde la carpeta detectores/ en la víctima.
sys.path.append(os.path.join(os.path.dirname(__file__), "..", "sensor"))

try:  # ejecución desde la raíz del proyecto
    from sensor.alerta import Alerta
except ImportError:  # ejecución directa en la VM víctima
    from alerta import Alerta


class DetectorDNS:
    def __init__(self, callback_alerta, ventana_segundos=3):
        self.callback_alerta = callback_alerta
        self.ventana_segundos = ventana_segundos
        # Para cada dominio: lista de (ip_respuesta, momento, ip_servidor).
        self.respuestas_recientes = defaultdict(list)
        self.ultimas_alertas = {}

    def procesar(self, paquete):
        if not paquete.haslayer(DNS):
            return

        dns = paquete[DNS]
        # Solo nos interesan las RESPUESTAS (qr == 1) que traen registros.
        if dns.qr != 1 or not paquete.haslayer(DNSRR):
            return

        try:
            dominio = paquete[DNSQR].qname.decode()
            ip_respuesta = self._rdata_a_texto(paquete[DNSRR].rdata)
            ip_servidor = paquete[IP].src if paquete.haslayer(IP) else "desconocida"
        except Exception:
            return

        ahora = time.time()
        historial = self.respuestas_recientes[dominio]
        # Descarta respuestas fuera de la ventana de tiempo.
        historial[:] = [
            h for h in historial if ahora - h[1] <= self.ventana_segundos
        ]

        riesgo = 0
        detalles = []

        # Señal: ¿ya había una respuesta distinta para el mismo dominio
        # en los últimos segundos?
        ips_previas = {h[0] for h in historial}
        if ips_previas and ip_respuesta not in ips_previas:
            riesgo += 70
            detalles.append(
                f"El dominio {dominio} recibió respuestas contradictorias: "
                f"{sorted(ips_previas)} vs {ip_respuesta}"
            )

        historial.append((ip_respuesta, ahora, ip_servidor))
        riesgo = min(riesgo, 100)

        if riesgo >= 50:
            clave = dominio
            # Evita repetir la misma alerta varias veces seguidas.
            if clave in self.ultimas_alertas and ahora - self.ultimas_alertas[clave] < 5:
                return
            self.ultimas_alertas[clave] = ahora

            ip_victima = paquete[IP].dst if paquete.haslayer(IP) else "esta_maquina"
            mac_atacante = (
                str(paquete[Ether].src).lower()
                if paquete.haslayer(Ether)
                else "desconocida"
            )
            alerta = Alerta(
                tipo="DNS_SPOOFING",
                ip_victima=ip_victima,
                mac_atacante=mac_atacante,
                riesgo=riesgo,
                detalle="; ".join(detalles),
            )
            self.callback_alerta(alerta)

    @staticmethod
    def _rdata_a_texto(rdata):
        """Normaliza el rdata de un registro DNS a texto comparable."""
        if isinstance(rdata, bytes):
            return rdata.decode(errors="replace")
        return str(rdata)
