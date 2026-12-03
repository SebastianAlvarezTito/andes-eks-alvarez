from contextlib import asynccontextmanager
import hashlib
import logging
import os
import time
from typing import Any

from fastapi import FastAPI, HTTPException, Query, Request, status
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
import psycopg2
from psycopg2.extras import RealDictCursor
from pydantic import BaseModel, Field

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(message)s",
)
logger = logging.getLogger("andes-api")

APP_VERSION = os.getenv("APP_VERSION", "v1.0.0")

CREATE_TABLE_SQL = """
CREATE TABLE IF NOT EXISTS products (
    id SERIAL PRIMARY KEY,
    name VARCHAR(150) NOT NULL,
    description TEXT NOT NULL DEFAULT '',
    price NUMERIC(10, 2) NOT NULL CHECK (price >= 0),
    stock INTEGER NOT NULL DEFAULT 0 CHECK (stock >= 0),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
"""


def get_db_connection():
    """Create a PostgreSQL connection from DATABASE_URL or discrete DB_* env vars."""
    database_url = os.getenv("DATABASE_URL")
    if database_url:
        return psycopg2.connect(database_url, connect_timeout=5)

    return psycopg2.connect(
        host=os.getenv("DB_HOST", "localhost"),
        port=int(os.getenv("DB_PORT", "5432")),
        dbname=os.getenv("DB_NAME", "andes_market"),
        user=os.getenv("DB_USER", "andes"),
        password=os.getenv("DB_PASSWORD", "andes123"),
        connect_timeout=5,
    )


def ensure_products_table() -> None:
    """Create the products table if it does not already exist."""
    with get_db_connection() as conn:
        with conn.cursor() as cur:
            cur.execute(CREATE_TABLE_SQL)
        conn.commit()


def serialize_product(row: dict[str, Any]) -> dict[str, Any]:
    """Convert PostgreSQL row types (Decimal, datetime) to JSON-serializable values."""
    created_at = row.get("created_at")
    return {
        "id": row["id"],
        "name": row["name"],
        "description": row["description"],
        "price": float(row["price"]),
        "stock": int(row["stock"]),
        "created_at": created_at.isoformat() if created_at else None,
    }


def run_cpu_stress(duration_ms: int) -> dict[str, Any]:
    """Burn CPU for approximately duration_ms milliseconds using SHA-256 hashing."""
    start = time.perf_counter()
    deadline = start + (duration_ms / 1000.0)
    iterations = 0
    payload = b"andes-market-hpa-load-test"

    while time.perf_counter() < deadline:
        payload = hashlib.sha256(payload).digest()
        iterations += 1

    elapsed_ms = round((time.perf_counter() - start) * 1000.0, 2)
    return {
        "target_ms": duration_ms,
        "elapsed_ms": elapsed_ms,
        "iterations": iterations,
    }


class ProductCreate(BaseModel):
    name: str = Field(..., min_length=1, max_length=150, description="Nombre del producto")
    description: str = Field(default="", max_length=1000, description="Descripción del producto")
    price: float = Field(..., ge=0, description="Precio en soles (PEN)")
    stock: int = Field(default=0, ge=0, description="Unidades disponibles")


@asynccontextmanager
async def lifespan(_: FastAPI):
    try:
        ensure_products_table()
        logger.info("Tabla 'products' verificada/creada al iniciar (%s).", APP_VERSION)
    except Exception as exc:
        logger.warning("No se pudo inicializar PostgreSQL en el arranque: %s", exc)
    yield


app = FastAPI(
    title="Andes Market API",
    version=APP_VERSION,
    lifespan=lifespan,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.exception_handler(HTTPException)
async def http_exception_handler(_: Request, exc: HTTPException) -> JSONResponse:
    return JSONResponse(
        status_code=exc.status_code,
        content={"detail": exc.detail, "version": APP_VERSION},
    )


@app.exception_handler(Exception)
async def unhandled_exception_handler(_: Request, exc: Exception) -> JSONResponse:
    logger.exception("Error inesperado en la API: %s", exc)
    return JSONResponse(
        status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
        content={"detail": "Error interno del servidor", "version": APP_VERSION},
    )


@app.get("/api/health")
def health_check() -> dict[str, Any]:
    """Liveness and general health endpoint reporting database connectivity."""
    db_status = "connected"
    try:
        with get_db_connection() as conn:
            with conn.cursor() as cur:
                cur.execute("SELECT 1;")
    except Exception as exc:
        logger.warning("Fallo de conexión a PostgreSQL en /api/health: %s", exc)
        db_status = "disconnected"

    return {
        "status": "ok",
        "database": db_status,
        "version": APP_VERSION,
    }


@app.get("/api/health/ready")
def readiness_check() -> JSONResponse:
    """Readiness probe endpoint verifying PostgreSQL connectivity."""
    try:
        ensure_products_table()
        return JSONResponse(
            status_code=status.HTTP_200_OK,
            content={"status": "ready", "database": "connected", "version": APP_VERSION},
        )
    except Exception as exc:
        logger.warning("Readiness falló: %s", exc)
        return JSONResponse(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            content={"status": "not_ready", "database": "disconnected", "version": APP_VERSION},
        )


@app.get("/api/products")
def list_products(
    stress: bool = Query(default=False, description="Activa carga de CPU opcional"),
    ms: int = Query(default=250, ge=10, le=10000, description="Duración de carga CPU en ms si stress=true"),
) -> dict[str, Any]:
    """List all products from PostgreSQL, creating the table if needed."""
    stress_metrics = run_cpu_stress(ms) if stress else None

    try:
        ensure_products_table()
        with get_db_connection() as conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT id, name, description, price, stock, created_at
                    FROM products
                    ORDER BY id DESC;
                    """
                )
                rows = cur.fetchall()
    except Exception as exc:
        logger.error("Error al listar productos: %s", exc)
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="No se pudo consultar la base de datos PostgreSQL",
        ) from exc

    response: dict[str, Any] = {
        "version": APP_VERSION,
        "count": len(rows),
        "products": [serialize_product(row) for row in rows],
    }
    if stress_metrics is not None:
        response["stress"] = stress_metrics
    return response


@app.post("/api/products", status_code=status.HTTP_201_CREATED)
def create_product(payload: ProductCreate) -> dict[str, Any]:
    """Insert a new product into PostgreSQL and return the created record."""
    clean_name = payload.name.strip()
    if not clean_name:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail="El nombre del producto no puede estar vacío",
        )

    try:
        ensure_products_table()
        with get_db_connection() as conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute(
                    """
                    INSERT INTO products (name, description, price, stock)
                    VALUES (%s, %s, %s, %s)
                    RETURNING id, name, description, price, stock, created_at;
                    """,
                    (clean_name, payload.description.strip(), payload.price, payload.stock),
                )
                created = cur.fetchone()
            conn.commit()
    except Exception as exc:
        logger.error("Error al crear producto: %s", exc)
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="No se pudo guardar el producto en PostgreSQL",
        ) from exc

    return {
        "version": APP_VERSION,
        "message": "Producto registrado correctamente",
        "product": serialize_product(created),
    }


@app.get("/api/stress")
def cpu_stress(
    ms: int = Query(default=250, ge=10, le=10000, description="Duración de carga CPU en milisegundos"),
) -> dict[str, Any]:
    """Dedicated CPU stress endpoint for testing Kubernetes HPA scaling."""
    metrics = run_cpu_stress(ms)
    return {
        "status": "completed",
        "version": APP_VERSION,
        **metrics,
    }
