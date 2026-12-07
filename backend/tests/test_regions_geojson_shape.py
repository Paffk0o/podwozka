"""First-line check of a region boundary before PostGIS sees it."""

import json

import pytest
from fastapi import HTTPException

from app.modules.regions.service import _validate_geojson_shape

pytestmark = pytest.mark.unit

RING = [[[0, 0], [0, 1], [1, 1], [1, 0], [0, 0]]]


def test_polygon_and_multipolygon_are_accepted_and_extra_keys_dropped() -> None:
    raw = _validate_geojson_shape({"type": "Polygon", "coordinates": RING, "crs": "x"})
    assert json.loads(raw) == {"type": "Polygon", "coordinates": RING}
    assert json.loads(_validate_geojson_shape({"type": "MultiPolygon", "coordinates": [RING]}))


@pytest.mark.parametrize(
    "area",
    [
        {"type": "Point", "coordinates": [20, 50]},
        {"type": "LineString", "coordinates": [[0, 0], [1, 1]]},
        {"type": "Polygon"},
        {"type": "Polygon", "coordinates": "nope"},
        {},
    ],
)
def test_other_shapes_or_missing_coordinates_are_rejected_with_422(area: dict[str, object]) -> None:
    with pytest.raises(HTTPException) as error:
        _validate_geojson_shape(area)
    assert error.value.status_code == 422
