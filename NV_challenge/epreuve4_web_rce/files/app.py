#!/usr/bin/env python3
"""
Panneau admin — façade chatbot + Log4j vuln.

"""
import os
from flask import Flask, request, jsonify, render_template, redirect
import jwt
import requests

app = Flask(__name__)
KEY = os.environ["JWT_HS256_KEY"]
FLAG = os.environ.get("FLAG_EPREUVE4", "ENSEIRB{missing}")
LOG_SVC = "http://127.0.0.1:9000/log"

def _auth():
    auth = request.headers.get("Authorization", "")
    if not auth.startswith("Bearer "):
        return None
    try:
        return jwt.decode(auth.split(" ", 1)[1], KEY, algorithms=["HS256"])
    except Exception:
        return None

@app.get("/")
def root():
    return redirect("/login")

@app.get("/login")
def login_page():
    return render_template("login.html")

@app.post("/login")
def login():
    data = request.get_json(force=True, silent=True) or {}
    token = jwt.encode(
        {"role": "user", "sub": data.get("username", "anon")},
        KEY,
        algorithm="HS256",
    )
    return jsonify(token=token, note="Compte utilisateur standard uniquement.")

@app.get("/admin/dashboard")
def dashboard():
    claims = _auth()
    if not claims or claims.get("role") != "admin":
        return jsonify(error="forbidden"), 403
    return jsonify(msg="Bienvenue admin", flag_if_you_found_it="pas si vite")

@app.get("/admin/chatbot")
def chatbot_page():
    claims = _auth()
    if not claims or claims.get("role") != "admin":
        return jsonify(error="forbidden"), 403
    return render_template("chatbot.html")

@app.post("/admin/chatbot")
def chatbot_send():
    claims = _auth()
    if not claims or claims.get("role") != "admin":
        return jsonify(error="forbidden"), 403
    msg = (request.get_json(force=True, silent=True) or {}).get("message", "")
    try:
        requests.post(LOG_SVC, json={"message": msg}, timeout=2)
    except Exception:
        pass
    return jsonify(reply="Message reçu, je transmets à l'équipe.")

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=80)
