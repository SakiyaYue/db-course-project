"""Real duplicate primary-key failure must roll back all business changes."""
import secrets

import pyodbc
import pytest

from app.dao import order_dao
from app.dao.common import query
from test_orders import _order_state


def test_duplicate_order_id_rolls_back_in_real_sql(dbo):
    prefix = secrets.token_hex(3).upper()
    oid = 'CD' + prefix
    def place(item):
        return order_dao.place_paid_order(dbo, oid,
            [{'item_id': item, 'product_id': 'P001', 'quantity': 1}],
            [{'item_id': item, 'spec_id': s} for s in ['S007','S004','S001']], [], True)
    before = _order_state(dbo)
    query(dbo, 'BEGIN TRANSACTION')
    try:
        query(dbo, "EXECUTE AS USER='web_guest_a'")
        try:
            place('CI' + prefix)
        finally:
            query(dbo, 'REVERT')
        after_first = _order_state(dbo)
        query(dbo, "EXECUTE AS USER='web_guest_a'")
        try:
            with pytest.raises(pyodbc.Error) as error:
                place('CJ' + prefix)
            assert any(f'({n})' in str(error.value) for n in (2601,2627))
        finally:
            query(dbo, 'REVERT')
        assert _order_state(dbo) == after_first
    finally:
        query(dbo, 'IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION')
    assert _order_state(dbo) == before
