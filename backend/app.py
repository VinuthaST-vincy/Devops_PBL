import os
import requests
from flask import Flask, jsonify, request

app = Flask(__name__)
NAME = os.environ.get("SERVICE_NAME", "service")

@app.route("/")
def home():
    return jsonify(service=NAME, status="ok")

@app.route("/call")
def call():
    target = request.args.get("target", "")
    try:
        r = requests.get(target, timeout=3)
        return jsonify(caller=NAME, target=target, result="ALLOWED", reply=r.json())
    except Exception as e:
        return jsonify(caller=NAME, target=target, result="BLOCKED", error=type(e).__name__), 504

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080)
