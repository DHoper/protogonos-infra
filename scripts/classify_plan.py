#!/usr/bin/env python3
"""讀 `terraform show -json` 的結果，決定這次變更能不能自動套用。

輸出：
  - stdout 第一行：none | auto | approval
  - --summary 指定的檔案：給人看的中文摘要（Markdown）

規則（改這裡要人核准，因為這個檔案本身被列為「防護設定」）：
  - 沒有任何變動 → none
  - 有刪除或重建 → approval
  - 新增或修改「會花錢」或「權限/安全」類資源 → approval
  - 這次 commit 改到 .github/ 或 scripts/（防護設定本身）→ approval
  - 其他（DNS、CloudFront 設定、S3 設定這類免費變更）→ auto
"""
import argparse
import json
import sys

# 免費、改錯也不會花錢或洩漏權限的資源：可以自動套用
FREE_PREFIXES = (
    "aws_s3_bucket",            # 含 policy / public_access_block / ownership_controls 等設定
    "aws_cloudfront_",
    "aws_acm_certificate",
    "aws_ssm_parameter",
    "aws_budgets_budget",
    "aws_ecr_lifecycle_policy",
    "cloudflare_dns_record",
)

# 權限與帳號安全：一律要人核准
SECURITY_PREFIXES = (
    "aws_iam_",
    "aws_s3_account_public_access_block",
    "aws_ebs_encryption_by_default",
    "aws_kms_",
    "aws_organizations_",
    "cloudflare_api_token",
)

# 常見付費資源的每月估價（東京，隨用隨付，美元）。沒列到的顯示「需估算」。
INSTANCE_HOURLY = {
    "t4g.nano": 0.0054, "t4g.micro": 0.0108, "t4g.small": 0.0216, "t4g.medium": 0.0432,
    "t3.micro": 0.0136, "t3.small": 0.0272,
}
DB_HOURLY = {"db.t4g.micro": 0.025, "db.t4g.small": 0.05, "db.t4g.medium": 0.101}
HOURS = 730

LABEL = {
    "create": "新增", "update": "修改", "delete": "刪除", "replace": "刪除後重建",
    "import": "匯入（登記現有資源）", "import+update": "匯入並修改",
}


def monthly_cost(rtype, after):
    after = after or {}
    if rtype == "aws_instance":
        h = INSTANCE_HOURLY.get(after.get("instance_type"))
        return f"約 US${h * HOURS:.1f}（不含硬碟、IP）" if h else "需估算"
    if rtype == "aws_db_instance":
        h = DB_HOURLY.get(after.get("instance_class"))
        storage = (after.get("allocated_storage") or 20) * 0.138
        return f"約 US${h * HOURS + storage:.1f}" if h else "需估算"
    if rtype == "aws_eip":
        return "約 US$3.65"
    if rtype == "aws_ebs_volume":
        return f"約 US${(after.get('size') or 0) * 0.096:.1f}"
    if rtype == "aws_lb":
        return "約 US$18 起"
    if rtype == "aws_nat_gateway":
        return "約 US$45 起（建議不要）"
    if rtype.startswith(FREE_PREFIXES):
        return "US$0"
    if rtype.startswith(SECURITY_PREFIXES):
        return "US$0"
    return "需估算"


def classify(plan, changed_files):
    rows, reasons = [], []
    for rc in plan.get("resource_changes", []):
        actions = rc["change"]["actions"]
        importing = "importing" in rc["change"]
        if actions in (["no-op"], ["read"]):
            if importing:
                rows.append(("import", rc))
            continue
        if "delete" in actions and "create" in actions:
            kind = "replace"
        elif "delete" in actions:
            kind = "delete"
        elif "create" in actions:
            kind = "create"
        else:
            kind = "import+update" if importing else "update"
        rows.append((kind, rc))

        rtype = rc["type"]
        if kind in ("delete", "replace"):
            reasons.append(f"會{LABEL[kind]} `{rc['address']}`")
        elif rtype.startswith(SECURITY_PREFIXES):
            reasons.append(f"改到權限或帳號安全設定 `{rc['address']}`")
        elif not rtype.startswith(FREE_PREFIXES):
            reasons.append(f"`{rtype}` 可能會花錢")

    guard = [f for f in changed_files if f.startswith((".github/", "scripts/"))]
    if guard:
        reasons.append("改到防護設定本身：" + "、".join(f"`{f}`" for f in guard))

    real = [r for r in rows if r[0] != "import"]
    if not rows and not guard:
        verdict = "none"
    elif reasons:
        verdict = "approval"
    else:
        verdict = "auto"
    return verdict, rows, reasons, real


def changed_keys(rc):
    """修改時，列出有變動的欄位名稱（不印值，避免把機密貼到公開的地方）。"""
    b, a = rc["change"].get("before") or {}, rc["change"].get("after") or {}
    unknown = rc["change"].get("after_unknown") or {}
    keys = sorted(k for k in set(a) | set(b) if a.get(k) != b.get(k) or unknown.get(k) is True)
    return keys


def render(verdict, rows, reasons):
    head = {
        "none": "### ✅ 沒有任何變動",
        "auto": "### ✅ 免費、安全的變更，會自動套用",
        "approval": "### ⏸️ 需要你核准才會套用",
    }[verdict]
    out = [head, ""]
    if reasons:
        out += ["**為什麼要核准：**", *[f"- {r}" for r in reasons], ""]
    if rows:
        out += ["| 動作 | 資源 | 每月費用 |", "|---|---|---|"]
        for kind, rc in rows:
            after = rc["change"].get("after")
            what = LABEL[kind]
            if kind in ("update", "import+update"):
                keys = changed_keys(rc)
                if keys:
                    what += "：" + "、".join(f"`{k}`" for k in keys[:8])
            out.append(f"| {what} | `{rc['address']}` | {monthly_cost(rc['type'], after)} |")
        out.append("")
    if verdict == "approval":
        out += [
            "**怎麼核准：** GitHub 會寄「Review pending deployments」信給你。打開 → 勾 `production` → "
            "**Approve and deploy**。不同意就按 Reject，什麼都不會改。",
        ]
    return "\n".join(out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("plan_json")
    ap.add_argument("--changed-files", default="")
    ap.add_argument("--summary", required=True)
    a = ap.parse_args()
    with open(a.plan_json, encoding="utf-8") as f:
        plan = json.load(f)
    changed = [x for x in a.changed_files.split() if x]
    verdict, rows, reasons, _ = classify(plan, changed)
    with open(a.summary, "w", encoding="utf-8") as f:
        f.write(render(verdict, rows, reasons) + "\n")
    print(verdict)


if __name__ == "__main__":
    sys.exit(main())
