"""Database helpers: connection pool + small query functions."""
import os

import mysql.connector
from mysql.connector import pooling
from dotenv import load_dotenv

load_dotenv()

DB_CONFIG = {
    "host": os.getenv("DB_HOST", "localhost"),
    "port": int(os.getenv("DB_PORT", "3306")),
    "user": os.getenv("DB_USER", "root"),
    "password": os.getenv("DB_PASSWORD", ""),
    "database": os.getenv("DB_NAME", "smart_lab"),
}

_pool = None


def get_db():
    """Get a connection from the pool (created on first use)."""
    global _pool
    if _pool is None:
        _pool = pooling.MySQLConnectionPool(pool_name="lab_pool", pool_size=5, **DB_CONFIG)
    return _pool.get_connection()


def query(sql, params=(), one=False):
    """Run a SELECT; returns list of dicts (or one dict if one=True)."""
    conn = get_db()
    cur = conn.cursor(dictionary=True)
    try:
        cur.execute(sql, params)
        rows = cur.fetchall()
    finally:
        cur.close()
        conn.close()
    if one:
        return rows[0] if rows else None
    return rows


def execute(sql, params=()):
    """Run INSERT / UPDATE / DELETE. Returns number of rows changed."""
    conn = get_db()
    cur = conn.cursor()
    try:
        cur.execute(sql, params)
        conn.commit()
        return cur.rowcount
    finally:
        cur.close()
        conn.close()


def call_proc(name, args):
    """Call a MySQL stored procedure."""
    conn = get_db()
    cur = conn.cursor()
    try:
        cur.callproc(name, args)
        conn.commit()
    finally:
        cur.close()
        conn.close()


Error = mysql.connector.Error
