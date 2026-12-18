"""Acciones defensivas en la interfaz de la VM Linux."""

import ipaddress
import re
import subprocess
import sys
from threading import Lock


_reglas = Lock()


def _mac_unicast(mac):
    if not isinstance(mac, str) or not re.fullmatch(r"[0-9a-fA-F]{2}(?::[0-9a-fA-F]{2}){5}", mac):
        raise ValueError("MAC inválida")
    mac = mac.lower()
    if int(mac[:2], 16) & 1 or mac == "00:00:00:00:00:00":
        raise ValueError("La MAC debe ser unicast")
    return mac


def _validar_interfaz(interfaz):
    if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_.-]{0,14}", interfaz):
        raise ValueError("Interfaz Linux inválida")


def _ejecutar(comando, *, comprobar=True):
    if sys.platform != "linux":
        raise OSError("La mitigación requiere Linux")
    return subprocess.run(comando, check=comprobar, capture_output=True, text=True, timeout=5)


def fijar_arp_estatico(ip_gateway, mac_real_gateway, interfaz):
    _validar_interfaz(interfaz)
    ip = str(ipaddress.IPv4Address(ip_gateway))
    mac = _mac_unicast(mac_real_gateway)
    _ejecutar(["ip", "neigh", "replace", ip, "lladdr", mac, "nud", "permanent", "dev", interfaz])


def _regla_mac(mac_atacante, interfaz):
    _validar_interfaz(interfaz)
    mac = _mac_unicast(mac_atacante)
    return [
        "INPUT", "-i", interfaz, "-m", "mac", "--mac-source", mac,
        "-m", "comment", "--comment", "proyecto-mitm", "-j", "DROP",
    ]


def bloquear_mac(mac_atacante, interfaz):
    regla = _regla_mac(mac_atacante, interfaz)
    iptables = ["iptables", "-w", "3"]
    with _reglas:
        if _ejecutar([*iptables, "-C", *regla], comprobar=False).returncode != 0:
            _ejecutar([*iptables, "-I", *regla])


def desbloquear_mac(mac_atacante, interfaz):
    regla = _regla_mac(mac_atacante, interfaz)
    with _reglas:
        _ejecutar(["iptables", "-w", "3", "-D", *regla])


def _regla_dns(interfaz, mac_dns_confiable, protocolo):
    _validar_interfaz(interfaz)
    if protocolo not in ("udp", "tcp"):
        raise ValueError("Protocolo DNS inválido")
    mac = _mac_unicast(mac_dns_confiable)
    return [
        "INPUT", "-i", interfaz, "-p", protocolo, "-m", protocolo,
        "--sport", "53", "-m", "mac", "!", "--mac-source", mac,
        "-m", "comment", "--comment", "proyecto-mitm-dns",
        "-j", "DROP",
    ]


def mitigar_dns(mac_dns_confiable, interfaz):
    """Descarta respuestas DNS ajenas al gateway de confianza y limpia caché."""
    reglas = [
        _regla_dns(interfaz, mac_dns_confiable, protocolo)
        for protocolo in ("udp", "tcp")
    ]
    iptables = ["iptables", "-w", "3"]
    with _reglas:
        for regla in reglas:
            if _ejecutar([*iptables, "-C", *regla], comprobar=False).returncode != 0:
                _ejecutar([*iptables, "-I", *regla])
        _ejecutar(["resolvectl", "flush-caches"])


def mitigar_arp(ip_gateway, mac_gateway, mac_atacante, interfaz):
    mac_gateway = _mac_unicast(mac_gateway)
    mac_atacante = _mac_unicast(mac_atacante)
    if mac_atacante == mac_gateway:
        raise ValueError("La alerta señala la MAC legítima del gateway")
    fijar_arp_estatico(ip_gateway, mac_gateway, interfaz)
    bloquear_mac(mac_atacante, interfaz)
