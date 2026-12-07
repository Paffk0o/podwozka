"""Celery task bodies run like in the worker: a fresh event loop per task, no broker needed."""

import uuid

import pytest

from app import worker

pytestmark = pytest.mark.integration


def test_tasks_run_in_their_own_event_loop() -> None:
    assert worker.sweep() == 0  # nothing to do on an empty database
    assert worker.expire_offer(str(uuid.uuid4())) is False  # unknown offer
    assert worker.reservations_tick() == (0, 0)


def test_payments_sweep_task() -> None:
    assert worker.payments_sweep() == 0  # nothing to do on an empty database
    schedule = worker.celery_app.conf.beat_schedule
    assert schedule["payments-sweep"]["task"] == "payments.sweep"
    assert schedule["payments-sweep"]["schedule"] == 60
