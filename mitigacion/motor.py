"""Registra las alertas y aplica la mitigación ARP si está habilitada."""

import logging
import os
import subprocess

from mitigacion.acciones import mitigar_arp
from mitigacion.base_datos import crear_tablas, guardar_alerta, marcar_mitigada


logger = logging.getLogger(__name__)


def manejar_alerta(alerta):
    """Registra una Alerta y devuelve su clave interna de SQLite."""
    datos = alerta.to_dict()
    crear_tablas()
    id_registro = guardar_alerta(datos)
    logger.warning(
        "Alerta registrada: tipo=%s riesgo=%s registro=%s",
        datos["tipo"],
        datos["riesgo"],
        id_registro,
    )
    if (
        os.getenv("MITM_MITIGACION_AUTOMATICA") == "1"
        and datos["tipo"] == "ARP_SPOOFING"
        and datos["riesgo"] >= 70
    ):
        _aplicar_mitigacion(id_registro, datos["mac_atacante"])
    return id_registro


def _aplicar_mitigacion(id_registro, mac_atacante):
    try:
        mitigar_arp(
            os.environ["MITM_IP_GATEWAY"],
            os.environ["MITM_MAC_GATEWAY"],
            mac_atacante,
            os.environ["MITM_INTERFAZ"],
        )
    except KeyError as error:
        logger.warning("Mitigación del registro %s pendiente. Falta configurar %s", id_registro, error.args[0])
        return
    except (ValueError, OSError, subprocess.SubprocessError) as error:
        logger.warning("Mitigación del registro %s incompleta. %s", id_registro, error)
        return

    marcar_mitigada(id_registro)
    logger.info("Mitigación aplicada al registro %s", id_registro)
