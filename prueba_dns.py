# prueba_dns.py
"""Script de prueba del detector de DNS spoofing.

Ejecutar en la VM víctima mientras se reproduce el ataque desde Kali:

    sudo python3 prueba_dns.py

Luego, desde el atacante, lanza el envenenamiento de DNS (ver lab/README.md).
Cuando lleguen respuestas contradictorias para el mismo dominio, se imprime
la alerta en formato JSON.
"""

from scapy.all import sniff

from detectores.dns_detector import DetectorDNS


def mostrar(alerta):
    print("[ALERTA DNS]", alerta.to_json())


def main():
    detector = DetectorDNS(callback_alerta=mostrar)
    print("Escuchando tráfico DNS (udp port 53). Ctrl+C para detener.")
    sniff(filter="udp port 53", prn=detector.procesar, store=False)


if __name__ == "__main__":
    main()
