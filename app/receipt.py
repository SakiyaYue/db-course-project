"""Build a display receipt from the amounts captured on each order line."""
from decimal import Decimal


def receipt_pricing(items):
    original = savings = reduction = Decimal("0.00")
    lines = []
    for item in items:
        amount = Decimal(item["original_amount"])
        discount = Decimal(item["product_discount"])
        share = Decimal(item["reduction_share"])
        rate = Decimal(item["discount_rate"])
        rate_label = {Decimal("1"): "原价", Decimal("0.9"): "会员九折", Decimal("0.8"): "分类八折"}.get(rate)
        if rate_label is None:
            rate_label = f"{(rate * 10).normalize():f} 折"
        lines.append({**item, "rate_label": rate_label, "has_discount": rate < 1,
                      "options_price": Decimal(item["unit_price"]) - Decimal(item["base_price_snapshot"]),
                      "discounted_amount": amount - discount})
        original += amount
        savings += discount
        reduction += share
    return {"lines": lines, "original": original, "savings": savings, "discounted": original - savings,
            "reduction": reduction, "total_savings": savings + reduction}
