"""
The placeholder SECRET_KEY must stop a deployed environment from booting.

SECRET_KEY signs every access token. Its fallback value is committed to a
public repository, so an environment running on it issues tokens anyone can
forge -- while looking completely healthy: logins succeed, the API answers,
nothing is logged. Refusing to start is the only failure mode that gets
noticed, which is the whole point of this guard.
"""
import pytest

from app.core import config


def test_deployed_environment_refuses_the_placeholder_key(monkeypatch):
    monkeypatch.setattr(config.settings, "SECRET_KEY", config.SECRET_KEY_INSEGURA)
    monkeypatch.setenv("RAILWAY_ENVIRONMENT_NAME", "production")

    with pytest.raises(RuntimeError, match="refusing to start"):
        config.validar_secret_key()


def test_app_env_also_counts_as_deployed(monkeypatch):
    """Anywhere this is ever hosted that is not Railway."""
    monkeypatch.setattr(config.settings, "SECRET_KEY", config.SECRET_KEY_INSEGURA)
    monkeypatch.delenv("RAILWAY_ENVIRONMENT_NAME", raising=False)
    monkeypatch.setenv("APP_ENV", "staging")

    with pytest.raises(RuntimeError):
        config.validar_secret_key()


def test_local_development_still_boots(monkeypatch, caplog):
    """The one place booting beats not booting -- but it says so."""
    monkeypatch.setattr(config.settings, "SECRET_KEY", config.SECRET_KEY_INSEGURA)
    monkeypatch.delenv("RAILWAY_ENVIRONMENT_NAME", raising=False)
    monkeypatch.delenv("APP_ENV", raising=False)

    with caplog.at_level("WARNING"):
        config.validar_secret_key()  # must not raise

    assert "insecure default" in caplog.text


def test_a_real_key_is_accepted_anywhere(monkeypatch):
    monkeypatch.setattr(config.settings, "SECRET_KEY", "a-real-and-sufficiently-long-secret")
    monkeypatch.setenv("RAILWAY_ENVIRONMENT_NAME", "production")

    config.validar_secret_key()  # must not raise
