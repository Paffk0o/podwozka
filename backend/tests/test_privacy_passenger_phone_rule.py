"""The passenger's phone (personal data) reaches only the assigned driver during the ride."""

import pytest

from app.modules.rides.models import Ride as RideRow
from app.modules.rides.schemas import RideStatus
from app.modules.rides.service import PASSENGER_PHONE_VISIBLE, passenger_phone_visible

pytestmark = pytest.mark.unit


@pytest.mark.parametrize("ride_status", list(RideStatus))
def test_passenger_phone_visibility_per_ride_status_and_view(ride_status: RideStatus) -> None:
    assigned = RideRow(status=ride_status, driver_id="d1")
    unassigned = RideRow(status=ride_status, driver_id=None)
    assert passenger_phone_visible(assigned, "driver") is (ride_status in PASSENGER_PHONE_VISIBLE)
    assert passenger_phone_visible(unassigned, "driver") is False
    assert passenger_phone_visible(assigned, "driver_preview") is False
    assert passenger_phone_visible(assigned, "passenger") is False
    assert passenger_phone_visible(assigned, "admin") is True
