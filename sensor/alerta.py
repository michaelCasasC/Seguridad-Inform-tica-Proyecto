"""Formato de alerta común para los detectores del proyecto."""

import itertools
import json
import time

_contador = itertools.count(1)


class Alerta:
    def __init__(self, tipo, ip_victima, mac_atacante, riesgo, detalle):
        if not 0 <= int(riesgo) <= 100:
            raise ValueError("riesgo debe estar entre 0 y 100")
        self.id = next(_contador)
        self.timestamp = time.strftime("%Y-%m-%dT%H:%M:%S")
        self.tipo = tipo
        self.ip_victima = ip_victima
        self.mac_atacante = mac_atacante
        self.riesgo = int(riesgo)
        self.detalle = detalle

    def to_json(self):
        return json.dumps(self.__dict__, ensure_ascii=False)

    def to_dict(self):
        return self.__dict__.copy()
