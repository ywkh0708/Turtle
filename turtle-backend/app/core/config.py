from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    database_url: str = "sqlite:///./turtle.db"
    jwt_secret: str = "change-me-in-prod"
    jwt_expire_minutes: int = 43200  # 30 days
    turtle_api_token: str = ""


settings = Settings()
