"""Panel local para consultar las alertas registradas por el motor."""

from flask import Flask, jsonify, render_template

from mitigacion.base_datos import crear_tablas, obtener_todas


def create_app():
    app = Flask(__name__)
    crear_tablas()

    @app.get("/")
    def index():
        return render_template("index.html")

    @app.get("/api/alertas")
    def api_alertas():
        return jsonify(obtener_todas())

    return app


if __name__ == "__main__":
    create_app().run(host="127.0.0.1", port=5000)
