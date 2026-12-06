"""Registro SQLite compartido por el motor y el dashboard."""

import sqlite3
from contextlib import closing
from pathlib import Path


RUTA_DB = Path(__file__).with_name("alertas.db")


def conectar():
    conexion = sqlite3.connect(RUTA_DB)
    conexion.row_factory = sqlite3.Row
    return conexion


def crear_tablas():
    with closing(conectar()) as conexion, conexion:
        conexion.execute("""
            CREATE TABLE IF NOT EXISTS alertas (
                id INTEGER PRIMARY KEY,
                id_alerta INTEGER NOT NULL,
                timestamp TEXT NOT NULL,
                tipo TEXT NOT NULL,
                ip_victima TEXT NOT NULL,
                mac_atacante TEXT NOT NULL,
                riesgo INTEGER NOT NULL CHECK (riesgo BETWEEN 0 AND 100),
                detalle TEXT NOT NULL,
                mitigada INTEGER NOT NULL DEFAULT 0 CHECK (mitigada IN (0, 1))
            )
        """)


def guardar_alerta(alerta_dict):
    """Guarda los datos de Alerta.to_dict() y devuelve la clave interna."""
    with closing(conectar()) as conexion, conexion:
        cursor = conexion.execute("""
            INSERT INTO alertas (
                id_alerta, timestamp, tipo, ip_victima, mac_atacante, riesgo, detalle
            ) VALUES (
                :id, :timestamp, :tipo, :ip_victima, :mac_atacante, :riesgo, :detalle
            )
        """, alerta_dict)
        return cursor.lastrowid


def marcar_mitigada(id_registro):
    """Actualiza el registro identificado por la clave devuelta al guardarlo."""
    with closing(conectar()) as conexion, conexion:
        conexion.execute("UPDATE alertas SET mitigada = 1 WHERE id = ?", (id_registro,))


def obtener_todas():
    """Devuelve hasta 100 alertas, desde la última registrada."""
    with closing(conectar()) as conexion:
        filas = conexion.execute("SELECT * FROM alertas ORDER BY id DESC LIMIT 100").fetchall()
        return [dict(fila) for fila in filas]
