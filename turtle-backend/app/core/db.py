from sqlalchemy import inspect, text
from sqlmodel import SQLModel, Session, create_engine

from .config import settings

connect_args = {"check_same_thread": False} if settings.database_url.startswith("sqlite") else {}
engine = create_engine(settings.database_url, echo=False, connect_args=connect_args)


def init_db() -> None:
    # Import models so their tables register on the metadata, then create.
    from app import models  # noqa: F401
    SQLModel.metadata.create_all(engine)
    # Lightweight compatibility migrations for deployments created before
    # these task fields were synced to the server. Keep this until Alembic is
    # introduced for the project.
    columns = {column["name"] for column in inspect(engine).get_columns("task")}
    additions = {
        "is_parked": "BOOLEAN NOT NULL DEFAULT false",
        "parked_at": "TIMESTAMP NULL",
        "resume_note": "VARCHAR NOT NULL DEFAULT ''",
        "project_id": "VARCHAR NULL REFERENCES validationproject(id)",
    }
    with engine.begin() as connection:
        for name, definition in additions.items():
            if name not in columns:
                connection.execute(text(f"ALTER TABLE task ADD COLUMN {name} {definition}"))


def get_session():
    with Session(engine) as session:
        yield session
