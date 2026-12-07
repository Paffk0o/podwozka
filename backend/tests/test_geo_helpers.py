"""Point encoding (lng, lat order!), great-circle distance and the offline ETA model."""

import struct

import pytest
from pydantic import ValidationError

from app.common.geo import point_wkt, wkb_point_latlng
from app.common.schemas import GeoPoint
from app.modules.dispatch.service import eta_from_distance
from app.modules.pricing.routing import haversine_m

pytestmark = pytest.mark.unit

LAT, LNG = 49.99, 20.06


def test_wkt_puts_longitude_before_latitude() -> None:
    assert point_wkt(LAT, LNG) == "SRID=4326;POINT(20.06 49.99)"


def test_not_yet_reloaded_ewkt_is_read_back_as_lat_lng() -> None:
    assert wkb_point_latlng(point_wkt(LAT, LNG)) == (LAT, LNG)


@pytest.mark.parametrize(
    "raw",
    [
        pytest.param(struct.pack("<BIIdd", 1, 0x20000001, 4326, LNG, LAT), id="ewkb-little-endian"),
        pytest.param(struct.pack("<BIdd", 1, 1, LNG, LAT), id="wkb-without-srid"),
        pytest.param(struct.pack(">BIdd", 0, 1, LNG, LAT), id="wkb-big-endian"),
    ],
)
def test_binary_point_is_decoded_to_lat_lng_from_bytes_and_hex(raw: bytes) -> None:
    assert wkb_point_latlng(raw) == (LAT, LNG)
    assert wkb_point_latlng(raw.hex()) == (LAT, LNG)


def test_haversine_is_zero_for_the_same_point_and_symmetric() -> None:
    a, b = GeoPoint(lat=49.99, lng=20.06), GeoPoint(lat=50.06, lng=19.94)
    assert haversine_m(a, a) == 0
    assert haversine_m(a, b) == pytest.approx(haversine_m(b, a))


def test_haversine_one_degree_of_latitude_is_about_111_km() -> None:
    d = haversine_m(GeoPoint(lat=50, lng=20), GeoPoint(lat=51, lng=20))
    assert d == pytest.approx(111_195, rel=1e-3)


def test_eta_is_zero_at_zero_distance_and_uses_road_factor_and_40_kmh() -> None:
    assert eta_from_distance(0) == 0
    assert eta_from_distance(1_000) == 117  # 1.3 km by road at 40 km/h


@pytest.mark.parametrize(
    ("lat", "lng", "valid"),
    [
        (90, 180, True),
        (-90, -180, True),
        (90.1, 0, False),
        (-90.1, 0, False),
        (0, 180.1, False),
        (0, -180.1, False),
    ],
)
def test_geo_point_accepts_only_real_coordinates(lat: float, lng: float, valid: bool) -> None:
    if valid:
        GeoPoint(lat=lat, lng=lng)
    else:
        with pytest.raises(ValidationError):
            GeoPoint(lat=lat, lng=lng)
