from fastapi import FastAPI

app = FastAPI(
    title="Expense API",
    description="Simple expense tracker used to demonstrate AWS infrastructure as code.",
    version="0.1.0",
)


@app.get("/health")
def health() -> dict[str, str]:
    """Liveness check used by the load balancer and ECS."""
    return {"status": "ok"}