# ¡Equipo, ya pueden iniciar!

La estructura inicial y el contrato común ya están preparados. Lean sus instrucciones en `instrucciones/` y el `README.md` antes de crear archivos; así mantenemos los mismos nombres y funciones durante la integración.

## Entregas por integrante

- **Michael:** sensor (`sensor/alerta.py`, `sensor/captura.py`), detector ARP (`detectores/arp_detector.py`) e integración final (`main.py`).
- **Jefferson:** laboratorio documentado (`lab/README.md`) y detector DNS (`detectores/dns_detector.py`).
- **Noelia:** base de datos, acciones y función común en `mitigacion/`; dashboard Flask en `dashboard/app.py` y `dashboard/templates/index.html`.
- **Lisseth:** plan de pruebas, recolección en `pruebas/plantilla_resultados.csv`, métricas, evidencias e informe.

## Acuerdos de interfaz

1. Usamos la clase `Alerta` de `sensor/alerta.py`; sus campos y tipos están descritos en el README.
2. Los detectores usan `procesar(paquete)` y entregan `Alerta` a `callback_alerta`.
3. Noelia mantiene el nombre `manejar_alerta(alerta)` para el callback de integración.
4. La captura usa `iniciar_captura(interfaz, callback_arp, callback_dns)`.
5. Cambios a nombres o campos se conversan primero. Trabajamos en ramas individuales indicadas en README.

Prueben tráfico de ataque y mitigación únicamente en las máquinas del laboratorio privado. Para que reciban este aviso, Michael debe compartir el enlace del repositorio o enviarles este archivo por el chat del grupo.
