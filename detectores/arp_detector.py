"""Detector de señales de ARP spoofing para el laboratorio del proyecto."""

import time
from collections import defaultdict

from scapy.all import ARP

from sensor.alerta import Alerta


class DetectorARP:
    """Mantiene observaciones ARP recientes y emite alertas de riesgo alto."""

    def __init__(
        self,
        ip_gateway,
        callback_alerta,
        mac_gateway_conocida=None,
        ventana_segundos=10,
        enfriamiento_segundos=5,
    ):
        if not callable(callback_alerta):
            raise TypeError("callback_alerta debe ser una función")
        self.ip_gateway = str(ip_gateway)
        self.mac_gateway_conocida = (
            str(mac_gateway_conocida).lower() if mac_gateway_conocida else None
        )
        self.callback_alerta = callback_alerta
        self.ventana_segundos = ventana_segundos
        self.enfriamiento_segundos = enfriamiento_segundos
        self.tabla_ip_mac = {}  # IP -> (MAC, última observación)
        self.conteo_ip_por_mac = defaultdict(dict)  # MAC -> {IP: última observación}
        self.solicitudes = defaultdict(list)  # IP consultada -> solicitudes recientes
        self.ultimas_alertas = {}  # (IP, MAC) -> hora

    def procesar(self, paquete):
        if not paquete.haslayer(ARP):
            return

        arp = paquete[ARP]
        ahora = time.time()
        self._limpiar_observaciones(ahora)

        if arp.op == 1:  # petición who-has: sirve para reconocer respuestas solicitadas
            ip_solicitante = str(arp.psrc)
            mac_solicitante = str(arp.hwsrc).lower()
            if ip_solicitante != "0.0.0.0":
                self.solicitudes[str(arp.pdst)].append(
                    (ip_solicitante, mac_solicitante, ahora)
                )
            return

        if arp.op != 2:  # solo respuestas is-at
            return

        ip_origen = str(arp.psrc)
        mac_origen = str(arp.hwsrc).lower()
        ip_destino = str(arp.pdst)
        mac_destino = str(arp.hwdst).lower()
        riesgo = 0
        detalles = []

        anterior = self.tabla_ip_mac.get(ip_origen)
        mac_referencia = (
            self.mac_gateway_conocida
            if ip_origen == self.ip_gateway and self.mac_gateway_conocida
            else (anterior[0] if anterior is not None else None)
        )
        if mac_referencia is not None and mac_referencia != mac_origen:
            riesgo += 50
            detalles.append(
                f"La IP {ip_origen} cambió de MAC {mac_referencia} a {mac_origen}"
            )
            if ip_origen == self.ip_gateway:
                riesgo += 30
                detalles.append("Cambió la MAC observada para la IP del gateway")

        if not self._respuesta_solicitada(
            ip_origen, ip_destino, mac_destino, ahora
        ):
            riesgo += 20
            detalles.append(f"Respuesta ARP no solicitada para {ip_origen}")
            # Un aviso no solicitado para el gateway es especialmente relevante
            # al comenzar la captura, antes de conocer su MAC legítima.
            if ip_origen == self.ip_gateway:
                riesgo += 30
                detalles.append("La respuesta no solicitada reclama ser el gateway")

        ips_de_mac = self.conteo_ip_por_mac[mac_origen]
        ips_de_mac[ip_origen] = ahora
        if len(ips_de_mac) > 3:
            riesgo += 20
            detalles.append(
                f"La MAC {mac_origen} reclama {len(ips_de_mac)} IPs distintas"
            )

        self.tabla_ip_mac[ip_origen] = (mac_origen, ahora)
        riesgo = min(riesgo, 100)
        if riesgo < 50:
            return

        clave = (ip_origen, mac_origen)
        ultima = self.ultimas_alertas.get(clave)
        if ultima is not None and ahora - ultima < self.enfriamiento_segundos:
            return
        self.ultimas_alertas[clave] = ahora

        alerta = Alerta(
            tipo="ARP_SPOOFING",
            ip_victima=ip_origen,
            mac_atacante=mac_origen,
            riesgo=riesgo,
            detalle="; ".join(detalles),
        )
        self.callback_alerta(alerta)

    def _respuesta_solicitada(self, ip_consultada, ip_destino, mac_destino, ahora):
        solicitudes = self.solicitudes.get(ip_consultada, [])
        for ip_solicitante, mac_solicitante, momento in solicitudes:
            if ahora - momento <= self.ventana_segundos:
                if ip_solicitante == ip_destino and mac_solicitante == mac_destino:
                    return True
        return False

    def _limpiar_observaciones(self, ahora):
        limite = self.ventana_segundos
        for mac, ips in list(self.conteo_ip_por_mac.items()):
            for ip, momento in list(ips.items()):
                if ahora - momento > limite:
                    del ips[ip]
            if not ips:
                del self.conteo_ip_por_mac[mac]

        for ip, solicitudes in list(self.solicitudes.items()):
            solicitudes[:] = [
                solicitud
                for solicitud in solicitudes
                if ahora - solicitud[2] <= limite
            ]
            if not solicitudes:
                del self.solicitudes[ip]

        for clave, momento in list(self.ultimas_alertas.items()):
            if ahora - momento > self.enfriamiento_segundos:
                del self.ultimas_alertas[clave]
