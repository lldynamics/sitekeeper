#!/usr/bin/env python3
"""Generate deterministic cross-platform backup ZIP fixtures under contracts/backup/fixtures/."""

import json
import os
import zipfile
from pathlib import Path

FIXTURES_DIR = Path(__file__).resolve().parent
FIXED_ZIP_TIME = (2026, 6, 15, 8, 30, 0)


def make_minimal_jpeg(marker_byte: int = 0x01) -> bytes:
    """Return a tiny valid JFIF JPEG byte sequence (1x1 grayscale SOF0) deterministically."""
    # Minimal valid JPEG (SOI + APP0 JFIF + DQT + SOF0 + DHT + SOS + image data + EOI)
    return bytes([
        0xFF, 0xD8,  # SOI
        0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00,
        0xFF, 0xDB, 0x00, 0x43, 0x00,
    ] + [16] * 64 + [
        0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x00, 0x01, 0x00, 0x01, 0x01, 0x01, 0x11, 0x00,
        0xFF, 0xC4, 0x00, 0x14, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x08,
        0xFF, 0xC4, 0x00, 0x14, 0x10, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0xFF, 0xDA, 0x00, 0x08, 0x01, 0x01, 0x00, 0x00, 0x3F, 0x00, marker_byte & 0x7F, 0xFF, 0xD9,
    ])


def make_minimal_pdf(label: str) -> bytes:
    """Return a deterministic single-page PDF 1.4 document."""
    stream = f"0 0 1 RG 2 w 12 16 64 40 re S ({label}) Tj\n".encode("ascii")
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 96 80] /Resources << >> /Contents 4 0 R >>",
        b"<< /Length " + str(len(stream)).encode("ascii") + b" >>\nstream\n" + stream + b"endstream",
    ]
    out = bytearray(b"%PDF-1.4\n")
    offsets = []
    for idx, obj in enumerate(objects, start=1):
        offsets.append(len(out))
        out.extend(f"{idx} 0 obj\n".encode("ascii"))
        out.extend(obj)
        out.extend(b"\nendobj\n")
    xref_pos = len(out)
    out.extend(b"xref\n0 5\n0000000000 65535 f \n")
    for off in offsets:
        out.extend(f"{off:010d} 00000 n \n".encode("ascii"))
    out.extend(f"trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n{xref_pos}\n%%EOF\n".encode("ascii"))
    return bytes(out)


def encode_json(obj: object) -> bytes:
    return (json.dumps(obj, ensure_ascii=False, indent=2, sort_keys=True) + "\n").encode("utf-8")


def write_deterministic_zip(output_path: Path, entries: list[tuple[str, bytes]]) -> None:
    tmp_path = output_path.with_suffix(".zip.tmp")
    with zipfile.ZipFile(tmp_path, mode="w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as zf:
        for arcname, payload in entries:
            info = zipfile.ZipInfo(filename=arcname, date_time=FIXED_ZIP_TIME)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.create_system = 3  # Unix
            info.external_attr = 0o644 << 16
            zf.writestr(info, payload)
    os.replace(tmp_path, output_path)


def make_readme(
    schema_version: int,
    app_version: str,
    app_build: str,
    exported_at: str,
    file_count: int,
    metadata_bytes: int,
    raw_files_bytes: int,
) -> bytes:
    lines = [
        "工地掌柜 备份包",
        f"生成时间: {exported_at}",
        f"备份格式: schema {schema_version}",
        f"应用版本: {app_version} ({app_build})",
        "清单文件: manifest.json",
        "数据索引: data/backup.json",
        f"原文件数量: {file_count}",
        f"数据索引大小: {metadata_bytes} B",
        f"原文件大小: {raw_files_bytes} B",
        "缺失文件: 0",
        "",
        "目录:",
        "files/photos/ 现场照片和整改照片",
        "files/drawings/ DWG/DXF/PDF 图纸",
        "files/project-documents/ 票据和项目资料",
        "files/quick-note-attachments/ 随手记媒体与工艺教程附件",
        "",
        "未发现缺失原文件。",
    ]
    return ("\n".join(lines) + "\n").encode("utf-8")


def build_v3_minimal_empty() -> None:
    exported_at = "2026-06-15 08:30:00Z"
    manifest = {
        "schemaVersion": 3,
        "appVersion": "1.0.4",
        "appBuild": "104",
        "appName": "工地掌柜",
        "exportedAt": exported_at,
        "metadataPath": "data/backup.json",
    }
    snapshot = {
        "schemaVersion": 3,
        "appVersion": "1.0.4",
        "appBuild": "104",
        "backupCreatedAt": exported_at,
        "materialItems": [],
        "quoteItems": [],
        "laborRecords": [],
        "projects": [],
        "dailyLogs": [],
        "historyRecords": [],
        "progressTasks": [],
        "siteTodos": [],
        "projectDrawings": [],
        "projectContacts": [],
        "projectFinancialRecords": [],
        "projectDocuments": [],
        "quickNotes": [],
        "projectWarehouseMovements": [],
        "templates": [],
        "materialPriceEntries": [],
        "materialSheetDrafts": [],
        "supplierProfiles": [],
        "constructionMethods": [],
        "favoriteMaterialKeys": [],
        "recentMaterialKeys": [],
        "userMaterials": [],
        "deletedUserMaterials": [],
        "hiddenPresetKeys": [],
        "photoFiles": [],
        "drawingFiles": [],
        "documentFiles": [],
        "quickNoteAttachmentFiles": [],
    }
    manifest_bytes = encode_json(manifest)
    metadata_bytes = encode_json(snapshot)
    readme_bytes = make_readme(3, "1.0.4", "104", exported_at, 0, len(metadata_bytes), 0)
    write_deterministic_zip(
        FIXTURES_DIR / "v3-minimal-empty.zip",
        [
            ("manifest.json", manifest_bytes),
            ("data/backup.json", metadata_bytes),
            ("README.txt", readme_bytes),
        ],
    )


def build_v3_cad() -> None:
    """Synthetic drawing, issue and annotations consumed by both platform suites."""
    with zipfile.ZipFile(FIXTURES_DIR / "v3-minimal-empty.zip") as source:
        manifest = json.loads(source.read("manifest.json"))
        snapshot = json.loads(source.read("data/backup.json"))
    for payload in (manifest, snapshot):
        payload.update(appVersion="1.0.5", appBuild="4")
    project = "10000000-0000-4000-8000-000000000001"
    drawing = "20000000-0000-4000-8000-000000000001"
    todo = "30000000-0000-4000-8000-000000000001"
    location = "Model (10000000.1234567890, 2.0000000000)"
    snapshot["projects"] = [{"id": project, "name": "CAD", "status": "进行中"}]
    snapshot["projectDrawings"] = [{
        "id": drawing, "projectId": project, "name": "CAD", "fileName": "plan.dxf",
        "fileType": "dxf", "version": "V1", "linkedTodoIDs": [todo],
        "cadWorkspace": {
            "scales": {"Model": 1.25}, "fallbackFont": "PingFangSC-Regular",
            "markups": [{
                "id": "40000000-0000-4000-8000-000000000001", "layoutName": "Model",
                "tool": "arrow", "color": "red", "text": "", "lineWidth": 2.6,
                "origin": {"x": 10000000, "y": 0}, "points": [{"x": 0, "y": 0}, {"x": 3, "y": 2}],
            }],
        },
    }]
    snapshot["siteTodos"] = [{
        "id": todo, "projectId": project, "title": "Check axis", "drawingIssueLocation": location,
        "cadAnchor": {"drawingID": drawing, "version": "V1", "layout": "Model", "location": location,
                      "x": 10000000.123456789, "y": 2},
    }]
    dxf = b"0\nSECTION\n2\nENTITIES\n0\nLINE\n8\n0\n10\n10000000\n20\n0\n11\n10000003\n21\n2\n0\nENDSEC\n0\nEOF\n"
    metadata = encode_json(snapshot)
    readme = make_readme(3, manifest["appVersion"], manifest["appBuild"], manifest["exportedAt"], 1, len(metadata), len(dxf))
    write_deterministic_zip(FIXTURES_DIR / "v3-cad.zip", [
        ("manifest.json", encode_json(manifest)), ("data/backup.json", metadata),
        ("README.txt", readme), ("files/drawings/plan.dxf", dxf),
    ])


def build_v3_full_golden() -> None:
    exported_at = "2026-06-15 08:30:00Z"
    proj_1 = "10000000-0000-4000-8000-000000000001"
    proj_2 = "10000000-0000-4000-8000-000000000002"
    plan_1 = "11000000-0000-4000-8000-000000000001"
    inst_1 = "12000000-0000-4000-8000-000000000001"
    inst_2 = "12000000-0000-4000-8000-000000000002"
    co_1 = "13000000-0000-4000-8000-000000000001"
    co_2 = "13000000-0000-4000-8000-000000000002"
    mat_1 = "20000000-0000-4000-8000-000000000001"
    mat_2 = "20000000-0000-4000-8000-000000000002"
    quote_1 = "30000000-0000-4000-8000-000000000001"
    quote_2 = "30000000-0000-4000-8000-000000000002"
    labor_1 = "40000000-0000-4000-8000-000000000001"
    labor_2 = "40000000-0000-4000-8000-000000000002"
    labor_3 = "40000000-0000-4000-8000-000000000003"
    log_1 = "50000000-0000-4000-8000-000000000001"
    log_photo_1 = "51000000-0000-4000-8000-000000000001"
    hist_1 = "60000000-0000-4000-8000-000000000001"
    hist_2 = "60000000-0000-4000-8000-000000000002"
    task_1 = "70000000-0000-4000-8000-000000000001"
    todo_1 = "80000000-0000-4000-8000-000000000001"
    todo_2 = "80000000-0000-4000-8000-000000000002"
    rev_1 = "81000000-0000-4000-8000-000000000001"
    rev_2 = "81000000-0000-4000-8000-000000000002"
    drawing_1 = "90000000-0000-4000-8000-000000000001"
    contact_1 = "A0000000-0000-4000-8000-000000000001"
    contact_2 = "A0000000-0000-4000-8000-000000000002"
    fin_1 = "B0000000-0000-4000-8000-000000000001"
    fin_2 = "B0000000-0000-4000-8000-000000000002"
    doc_1 = "C0000000-0000-4000-8000-000000000001"
    doc_hist_1 = "C1000000-0000-4000-8000-000000000001"
    doc_hist_2 = "C1000000-0000-4000-8000-000000000002"
    note_1 = "D0000000-0000-4000-8000-000000000001"
    note_att_1 = "D1000000-0000-4000-8000-000000000001"
    wh_1 = "E0000000-0000-4000-8000-000000000001"
    wh_2 = "E0000000-0000-4000-8000-000000000002"
    tpl_1 = "F0000000-0000-4000-8000-000000000001"
    tpl_2 = "F0000000-0000-4000-8000-000000000002"
    price_1 = "F1000000-0000-4000-8000-000000000001"
    draft_1 = "F2000000-0000-4000-8000-000000000001"
    draft_item_1 = "F2100000-0000-4000-8000-000000000001"
    supplier_1 = "F3000000-0000-4000-8000-000000000001"
    method_1 = "F4000000-0000-4000-8000-000000000001"
    method_att_1 = "F4100000-0000-4000-8000-000000000001"
    user_mat_1 = "F5000000-0000-4000-8000-000000000001"
    del_mat_1 = "F6000000-0000-4000-8000-000000000001"

    manifest = {
        "schemaVersion": 3,
        "appVersion": "1.0.4",
        "appBuild": "104",
        "appName": "工地掌柜",
        "exportedAt": exported_at,
        "metadataPath": "data/backup.json",
    }

    snapshot = {
        "schemaVersion": 3,
        "appVersion": "1.0.4",
        "appBuild": "104",
        "backupCreatedAt": exported_at,
        "legacyDateProvenance": [
            {
                "path": f"projects/{proj_2}/startDate",
                "originalText": "2025-11-01",
                "interpretation": "calendar-day-preserved-origin-unverified",
                "sourceSchemaVersion": 2,
            }
        ],
        "projects": [
            {
                "id": proj_1,
                "name": "滨江商业综合体机电安装",
                "location": "A区3号楼",
                "status": "进行中",
                "customerName": "华润建设集团",
                "customerPhone": "13800138000",
                "startDate": "2026-06-01",
                "expectedEndDate": "2026-12-31",
                "managerName": "李工",
                "contractAmount": "12500.50",
                "paidAmount": "0",
                "paymentStatus": "部分收款",
                "materialCost": "",
                "laborCost": "3200.25",
                "requiredDocumentCategories": [
                    "施工技术",
                    "施工物资",
                    "施工记录",
                    "过程验收",
                    "竣工验收",
                ],
                "paymentPlans": [
                    {
                        "id": plan_1,
                        "title": "主合同收款计划",
                        "direction": "收入",
                        "counterparty": "华润建设集团",
                        "installments": [
                            {
                                "id": inst_1,
                                "title": "进度款一期",
                                "dueDate": "2026-07-01",
                                "amount": "10000",
                                "isRetention": False,
                            },
                            {
                                "id": inst_2,
                                "title": "质保金",
                                "dueDate": "2026-12-31",
                                "amount": "2500.50",
                                "isRetention": True,
                            },
                        ],
                        "isArchived": False,
                        "remindersEnabled": True,
                        "createdAt": "2026-06-01T09:00:00.000Z",
                    }
                ],
                "changeOrders": [
                    {
                        "id": co_1,
                        "title": "地下室桥架改道增项",
                        "detail": "因暖通管线冲突调整桥架标高",
                        "proposedAmount": "3500",
                        "confirmedAmount": "3200.50",
                        "requester": "甲方现场代表",
                        "createdAt": "2026-06-10T02:00:00.000Z",
                        "confirmationState": "confirmed",
                        "confirmedBy": "王总监",
                        "confirmedAt": "2026-06-12",
                        "confirmationNote": "按核定工程量确认",
                        "documentIDs": [doc_1],
                    },
                    {
                        "id": co_2,
                        "title": "临时配电箱迁移",
                        "detail": "待现场核价",
                        "proposedAmount": "",
                        "confirmedAmount": "",
                        "requester": "总包机电部",
                        "createdAt": "2026-06-14T04:15:00.000Z",
                        "confirmationState": "pendingConfirmation",
                        "confirmedBy": "",
                        "confirmedAt": None,
                        "confirmationNote": "",
                        "documentIDs": [],
                    },
                ],
                "businessQuoteVersion": "V2",
            },
            {
                "id": proj_2,
                "name": "二期地下车库照明改造",
                "location": "B2层",
                "status": "已归档",
                "customerName": "城市更新公司",
                "customerPhone": "13900139000",
                "startDate": "2025-11-01",
                "expectedEndDate": "2026-03-15",
                "managerName": "周工",
                "contractAmount": "8000",
                "paidAmount": "8000",
                "paymentStatus": "已收款",
                "materialCost": "0",
                "laborCost": "",
                "requiredDocumentCategories": [
                    "施工技术",
                    "施工物资",
                    "施工测量",
                    "施工记录",
                    "施工试验",
                    "施工管理",
                    "过程验收",
                    "竣工验收",
                ],
            },
        ],
        "materialItems": [
            {
                "id": mat_1,
                "name": "BV 铜芯线",
                "quantity": "120",
                "unit": "米",
                "unitPrice": "12500.50",
                "specification": "2.5mm²",
                "brand": "远东电缆",
                "supplier": "恒达机电物资",
                "purchaseStatus": "已进场",
                "arrivalDate": "2026-06-05",
                "projectId": proj_1,
            },
            {
                "id": mat_2,
                "name": "镀锌线管",
                "quantity": "12.5",
                "unit": "根",
                "unitPrice": "",
                "specification": "DN25",
                "brand": "",
                "supplier": "",
                "purchaseStatus": "未采购",
                "arrivalDate": "",
                "projectId": None,
            },
        ],
        "quoteItems": [
            {
                "id": quote_1,
                "name": "配电箱安装调试",
                "unitPrice": "12500.50",
                "quantity": "1",
                "unit": "台",
                "notes": "含二次接线",
                "taxRate": "9",
                "discountRate": "0",
                "versionName": "V2",
                "status": "已确认",
                "customerConfirmedDate": "2026-06-10",
                "contractAmount": "12500.50",
                "projectId": proj_1,
            },
            {
                "id": quote_2,
                "name": "临时照明布线",
                "unitPrice": "0",
                "quantity": "",
                "unit": "项",
                "notes": "",
                "taxRate": "0",
                "discountRate": "0",
                "versionName": "V1",
                "status": "草稿",
                "customerConfirmedDate": "",
                "contractAmount": "",
                "projectId": None,
            },
        ],
        "laborRecords": [
            {
                "id": labor_1,
                "date": "2026-06-14",
                "workers": "3",
                "hours": "8",
                "workloadUnit": "hour",
                "unitRate": "45",
                "workType": "电工",
                "teamName": "一班组",
                "isSettled": False,
                "note": "一层主干桥架穿线",
                "projectId": proj_1,
            },
            {
                "id": labor_2,
                "date": "2026-06-15",
                "workers": "2",
                "hours": "1.5",
                "workloadUnit": "workday",
                "unitRate": "350",
                "workType": "焊工",
                "teamName": "二班组",
                "isSettled": True,
                "note": "支架焊接",
                "projectId": proj_1,
            },
            {
                "id": labor_3,
                "date": "2026-06-10",
                "workers": "",
                "hours": "0",
                "workloadUnit": "legacyUnspecified",
                "unitRate": "",
                "workType": "杂工",
                "teamName": "",
                "isSettled": False,
                "note": "待核定单位",
                "projectId": None,
            },
        ],
        "dailyLogs": [
            {
                "id": log_1,
                "date": "2026-06-15T08:30:00.000Z",
                "weather": "晴 26°C",
                "content": "完成3层强电间配电箱定位及桥架接地跨接",
                "workers": "5",
                "photoFileName": None,
                "photos": [
                    {
                        "id": log_photo_1,
                        "fileName": "photo-001.jpg",
                        "note": "接地跨接线施工完成",
                        "tag": "现场",
                        "sourcePhotoID": None,
                    }
                ],
                "safety": "班前交底已完成，临边防护完好",
                "materials": "BV2.5 铜芯线到场120米",
                "tomorrowPlan": "进行管内穿线及绝缘测试",
                "qualityIssue": "无",
                "rectification": "",
                "confirmer": "李工",
                "linkedConstructionMethodIDs": [method_1],
                "projectId": proj_1,
            }
        ],
        "historyRecords": [
            {
                "id": hist_1,
                "tool": "压降计算",
                "input": "20A / 50m / 4mm² / 220V",
                "result": "压降 8.75V (3.98%)",
                "date": "2026-06-15T06:00:00.000Z",
                "projectId": proj_1,
            },
            {
                "id": hist_2,
                "tool": "坡度高差",
                "input": "水平距离 12m / 坡度 2%",
                "result": "高差 0.240 m",
                "date": "2026-06-15",
                "projectId": None,
            },
        ],
        "progressTasks": [
            {
                "id": task_1,
                "projectId": proj_1,
                "title": "A区3号楼强电干线敷设",
                "startDate": "2026-06-01",
                "dueDate": "2026-06-30",
                "completion": 0.65,
                "note": "已完成1-3层",
            }
        ],
        "siteTodos": [
            {
                "id": todo_1,
                "title": "强电井洞口防火封堵整改",
                "owner": "王队长",
                "dueDate": "2026-06-18",
                "priority": "高",
                "issueType": "安全",
                "drawingIssueLocation": "3F-强电井",
                "drawingIssueLayerOrPage": "E-03",
                "drawingIssueMeasurement": "300x200mm",
                "drawingIssueCloseEvidence": "已使用防火泥封堵并复验",
                "rectificationBeforePhotoFileName": "photo-001.jpg",
                "rectificationAfterPhotoFileName": None,
                "isDone": True,
                "completedAt": "2026-06-15T08:25:00.000Z",
                "review": {
                    "status": "closed",
                    "reviewer": "张监理",
                    "history": [
                        {
                            "id": rev_1,
                            "outcome": "returned",
                            "reviewedAt": "2026-06-14T10:00:00.000Z",
                            "reviewer": "张监理",
                            "note": "边缘封堵不严密",
                        },
                        {
                            "id": rev_2,
                            "outcome": "passed",
                            "reviewedAt": "2026-06-15T08:25:00.000Z",
                            "reviewer": "张监理",
                            "note": "复验合格",
                        },
                    ],
                    "pendingNote": None,
                },
                "note": "整改闭环完成",
                "linkedConstructionMethodIDs": [method_1],
                "projectId": proj_1,
            },
            {
                "id": todo_2,
                "title": "核对灯具进场合格证",
                "owner": "李工",
                "dueDate": "2026-06-20",
                "priority": "低",
                "issueType": "材料",
                "drawingIssueLocation": "",
                "drawingIssueLayerOrPage": "",
                "drawingIssueMeasurement": "",
                "drawingIssueCloseEvidence": "",
                "rectificationBeforePhotoFileName": None,
                "rectificationAfterPhotoFileName": None,
                "isDone": False,
                "completedAt": None,
                "review": None,
                "note": "",
                "linkedConstructionMethodIDs": [],
                "projectId": proj_1,
            },
        ],
        "projectDrawings": [
            {
                "id": drawing_1,
                "projectId": proj_1,
                "name": "三层动力配电平面图",
                "drawingNumber": "E-03",
                "discipline": "电气",
                "floorArea": "3F",
                "fileName": "plan-001.pdf",
                "fileType": "pdf",
                "version": "V1",
                "isCurrentVersion": True,
                "issuedAt": "2026-06-01",
                "receiver": "李工",
                "relatedLogDate": "2026-06-15",
                "linkedTodoIDs": [todo_1],
                "linkedLogIDs": [log_1],
                "linkedDocumentIDs": [doc_1],
                "issueStatus": "无问题",
                "issueNote": "",
                "fileAvailabilityStatus": "available",
                "fileAvailabilityCheckedAt": "2026-06-15T08:00:00.000Z",
                "externalOpenFailureReason": "",
                "externalOpenFailedAt": "",
                "importedAt": "2026-06-01T09:00:00.000Z",
                "note": "正式施工图",
            }
        ],
        "projectContacts": [
            {
                "id": contact_1,
                "projectId": proj_1,
                "relatedProjectIds": [proj_2],
                "name": "陈经理",
                "role": "业主",
                "company": "华润建设集团",
                "phone": "13800138001",
                "note": "甲方工程部负责人",
            },
            {
                "id": contact_2,
                "projectId": proj_1,
                "relatedProjectIds": [],
                "name": "刘供货",
                "role": "供应商",
                "company": "恒达机电物资",
                "phone": "13900139002",
                "note": "",
            },
        ],
        "projectFinancialRecords": [
            {
                "id": fin_1,
                "projectId": proj_1,
                "date": "2026-06-12",
                "direction": "收入",
                "category": "收款",
                "amount": "12500.50",
                "counterparty": "华润建设集团",
                "invoiceNumber": "INV-20260612-01",
                "linkedDocumentIds": [doc_1],
                "status": "正式",
                "dueDate": "",
                "reminderStatus": "已处理",
                "note": "一期进度款到账",
                "paymentAllocation": {
                    "planID": plan_1,
                    "installmentID": inst_1,
                },
            },
            {
                "id": fin_2,
                "projectId": proj_1,
                "date": "2026-06-14",
                "direction": "支出",
                "category": "材料",
                "amount": "0",
                "counterparty": "恒达机电物资",
                "invoiceNumber": "",
                "linkedDocumentIds": [],
                "status": "草稿",
                "dueDate": "2026-06-30",
                "reminderStatus": "待提醒",
                "note": "材料暂估待对账",
                "origin": {
                    "materialItemID": mat_1,
                    "warehouseMovementID": wh_1,
                    "unitPrice": "100",
                },
            },
        ],
        "projectDocuments": [
            {
                "id": doc_1,
                "projectId": proj_1,
                "title": "A区3层电气隐蔽验收资料",
                "category": "施工记录",
                "fileName": "doc-001.pdf",
                "fileType": "pdf",
                "pageCount": 4,
                "amount": "12500.50",
                "linkedFinancialRecordId": fin_1,
                "linkedConstructionMethodIDs": [method_1],
                "submissionStatus": "已归档",
                "responsiblePerson": "李工",
                "formedAt": "2026-06-12",
                "archiveNumber": "DOC-2026-001",
                "workSection": "强电分部",
                "createdAt": "2026-06-12T03:00:00.000Z",
                "note": "已签字盖章归档",
                "statusHistory": [
                    {
                        "id": doc_hist_1,
                        "fromStatus": "未报验",
                        "toStatus": "已报验",
                        "operatorName": "李工",
                        "changedAt": "2026-06-12T04:00:00.000Z",
                        "reason": "提交监理报验",
                    },
                    {
                        "id": doc_hist_2,
                        "fromStatus": "已报验",
                        "toStatus": "已归档",
                        "operatorName": "张监理",
                        "changedAt": "2026-06-13T06:00:00.000Z",
                        "reason": "审核通过并归档",
                    },
                ],
                "versionNumber": 1,
                "versionState": "当前版",
                "replacesDocumentId": None,
                "replacedByDocumentId": None,
            }
        ],
        "quickNotes": [
            {
                "id": note_1,
                "title": "现场配电箱回路核对清单",
                "content": "3AL1箱需增加一组备用回路标签。",
                "projectId": proj_1,
                "createdAt": "2026-06-15T08:00:00.000Z",
                "updatedAt": "2026-06-15T08:30:00.000Z",
                "attachments": [
                    {
                        "id": note_att_1,
                        "kind": "file",
                        "fileName": "note-001.txt",
                        "originalName": "回路核对说明.txt",
                        "createdAt": "2026-06-15T08:05:00.000Z",
                        "durationSeconds": None,
                    }
                ],
            }
        ],
        "projectWarehouseMovements": [
            {
                "id": wh_1,
                "projectId": proj_1,
                "date": "2026-06-05",
                "movementType": "入库",
                "materialName": "BV 铜芯线",
                "specification": "2.5mm²",
                "unit": "米",
                "quantity": "120",
                "counterparty": "恒达机电物资",
                "handler": "库管员小赵",
                "note": "验收入库",
                "linkedDocumentIds": [doc_1],
                "createdAt": "2026-06-05T02:30:00.000Z",
                "origin": {
                    "materialItemID": mat_1,
                    "warehouseMovementID": None,
                    "unitPrice": "2.40",
                },
            },
            {
                "id": wh_2,
                "projectId": proj_1,
                "date": "2026-06-14",
                "movementType": "出库",
                "materialName": "BV 铜芯线",
                "specification": "2.5mm²",
                "unit": "米",
                "quantity": "40",
                "counterparty": "一班组",
                "handler": "库管员小赵",
                "note": "三层穿线领料",
                "linkedDocumentIds": [],
                "createdAt": "2026-06-14T01:00:00.000Z",
                "origin": None,
            },
        ],
        "templates": [
            {
                "id": tpl_1,
                "name": "强电标准报价项",
                "category": "报价模板",
                "content": "配电箱安装 ¥12500.50/台",
            },
            {
                "id": tpl_2,
                "name": "常规施工日志模板",
                "category": "日志模板",
                "content": "今日完成施工部位：\n质量安全检查：",
            },
        ],
        "materialPriceEntries": [
            {
                "id": price_1,
                "name": "BV 铜芯线",
                "specification": "2.5mm²",
                "brand": "远东电缆",
                "unit": "卷(100m)",
                "referencePrice": "240.00",
                "supplier": "恒达机电物资",
                "category": "电线",
                "note": "含税出厂参考价",
                "updatedAt": "2026-06-01T08:00:00.000Z",
            }
        ],
        "materialSheetDrafts": [
            {
                "id": draft_1,
                "title": "6月中旬采购申请单",
                "projectId": proj_1,
                "isArchived": False,
                "exportProjectName": "滨江商业综合体机电安装",
                "exportPreparer": "李工",
                "exportDate": "2026-06-15",
                "items": [
                    {
                        "id": draft_item_1,
                        "name": "镀锌桥架",
                        "specification": "200x100",
                        "unit": "米",
                        "quantity": "10",
                        "unitPrice": "125.50",
                        "laborCost": "0",
                        "supplier": "恒达机电物资",
                        "usageLocation": "3F走廊",
                        "note": "",
                        "attachmentData": None,
                        "attachmentFileName": None,
                    }
                ],
                "createdAt": "2026-06-15T07:00:00.000Z",
                "updatedAt": "2026-06-15T08:00:00.000Z",
            }
        ],
        "supplierProfiles": [
            {
                "id": supplier_1,
                "name": "恒达机电物资",
                "category": "电线电缆",
                "contact": "刘供货",
                "phone": "13900139002",
                "address": "建材城B区12号",
                "note": "支持月结对账",
                "updatedAt": "2026-06-01T08:00:00.000Z",
            }
        ],
        "constructionMethods": [
            {
                "id": method_1,
                "title": "明装金属桥架接地跨接工艺",
                "trade": "电气安装",
                "versionName": "V1",
                "publishStatus": "已发布",
                "tutorialBody": "所有金属桥架非镀锌连接处均应做铜编织带跨接。",
                "tutorialAttachments": [{
                    "id": "74000000-0000-4000-8000-000000000002",
                    "kind": "file",
                    "fileName": "note-001.txt",
                    "originalName": "施工教程.txt",
                    "createdAt": "2026-06-01T08:00:00.000Z",
                    "durationSeconds": None,
                }],
                "procedureSteps": ["清理连接面漆膜", "安装跨接铜编织带并紧固防松垫圈"],
                "qualityChecklist": ["跨接截面积不小于4mm²"],
                "safetyChecklist": ["高处作业佩戴安全带"],
                "attachments": [
                    {
                        "id": method_att_1,
                        "kind": "file",
                        "fileName": "note-001.txt",
                        "originalName": "跨接工艺说明.txt",
                        "createdAt": "2026-06-01T08:00:00.000Z",
                        "durationSeconds": None,
                    }
                ],
                "sourceID": "method-pack-e-001",
                "sourceURL": "https://contracts.example.invalid/methods/e-001",
                "sourceVersion": "2026.1",
                "sourceUpdatedAt": "2026-06-01",
                "relatedStandards": ["GB 50303-2015"],
                "relatedTemplates": [
                    {
                        "title": "强电施工记录模板",
                        "href": "sitekeeper://templates/electrical-log",
                    }
                ],
                "relatedArticles": [
                    {
                        "title": "桥架接地验收要点",
                        "href": "https://contracts.example.invalid/articles/tray-grounding",
                    }
                ],
                "updatedAt": "2026-06-01T08:00:00.000Z",
            }
        ],
        "userMaterials": [
            {
                "id": user_mat_1,
                "name": "铜编织带",
                "specification": "4mm²×200mm",
                "unit": "条",
                "category": "辅材/五金",
            }
        ],
        "deletedUserMaterials": [
            {
                "id": del_mat_1,
                "name": "旧款白炽灯泡",
                "specification": "40W",
                "unit": "个",
                "category": "灯具",
            }
        ],
        "favoriteMaterialKeys": ["wire|2.5mm²|卷(100m)"],
        "recentMaterialKeys": ["wire|2.5mm²|卷(100m)"],
        "hiddenPresetKeys": ["cable|yjv 3x4+2x2.5|米"],
        "photoFiles": [],
        "drawingFiles": [],
        "documentFiles": [],
        "quickNoteAttachmentFiles": [],
    }

    photo_bytes = make_minimal_jpeg(0x11)
    drawing_bytes = make_minimal_pdf("PLAN-001")
    doc_bytes = make_minimal_pdf("DOC-001")
    note_bytes = "现场配电箱回路核对：\n1. 3AL1 增加备用回路标识\n2. 核实接地跨接铜编织带规格\n".encode("utf-8")

    files = [
        ("files/photos/photo-001.jpg", photo_bytes),
        ("files/drawings/plan-001.pdf", drawing_bytes),
        ("files/project-documents/doc-001.pdf", doc_bytes),
        ("files/quick-note-attachments/note-001.txt", note_bytes),
    ]
    raw_files_bytes = sum(len(data) for _, data in files)

    manifest_bytes = encode_json(manifest)
    metadata_bytes = encode_json(snapshot)
    readme_bytes = make_readme(3, "1.0.4", "104", exported_at, len(files), len(metadata_bytes), raw_files_bytes)

    write_deterministic_zip(
        FIXTURES_DIR / "v3-full-golden.zip",
        [
            ("manifest.json", manifest_bytes),
            ("data/backup.json", metadata_bytes),
            *files,
            ("README.txt", readme_bytes),
        ],
    )


def build_v2_legacy_golden() -> None:
    exported_at = "2025-11-20 14:30"
    proj_1 = "70000000-0000-4000-8000-000000000001"
    labor_1 = "71000000-0000-4000-8000-000000000001"
    doc_1 = "72000000-0000-4000-8000-000000000001"
    fin_1 = "73000000-0000-4000-8000-000000000001"
    drawing_1 = "74000000-0000-4000-8000-000000000001"
    method_1 = "75000000-0000-4000-8000-000000000001"
    log_1 = "76000000-0000-4000-8000-000000000001"
    note_1 = "77000000-0000-4000-8000-000000000001"

    manifest = {
        "schemaVersion": 2,
        "appVersion": "1.0.0",
        "appBuild": "50",
        "appName": "工地掌柜",
        "exportedAt": exported_at,
        "metadataPath": "data/backup.json",
    }

    # Intentionally tests:
    # - schemaVersion 2 + legacy yyyy-MM-dd HH:mm UTC dates
    # - missing optional arrays
    # - missing LaborRecord.workloadUnit -> decodes as legacyUnspecified
    # - singular ProjectFinancialRecord.linkedDocumentId -> decodes as [doc_1]
    # - legacy ConstructionMethod.steps / qualityStandard / safetyNotes + tutorialTextSize
    # - unknown future fields at top level and record level
    # - legacy ignored paymentRecords array
    snapshot = {
        "schemaVersion": 2,
        "appVersion": "1.0.0",
        "appBuild": "50",
        "backupCreatedAt": exported_at,
        "futureTopLevelMeta": {
            "exporterEngine": "legacy-test",
            "flags": [1, 2],
        },
        "projects": [
            {
                "id": proj_1,
                "name": "旧版二期改造项目",
                "location": "老厂区",
                "status": "进行中",
                "startDate": "2025-11-01",
                "expectedEndDate": "2026-03-01",
                "contractAmount": "50000",
                "paidAmount": "12500.50",
                "paymentStatus": "部分收款",
                "futureProjectField": "ignored-on-import",
            }
        ],
        "laborRecords": [
            {
                "id": labor_1,
                "date": "2025-11-19 09:15",
                "workers": "2",
                "hours": "8",
                "unitRate": "300",
                "workType": "水电工",
                "teamName": "老张班组",
                "isSettled": False,
                "note": "未记录workloadUnit字段的旧记录",
                "projectId": proj_1,
            }
        ],
        "projectDocuments": [
            {
                "id": doc_1,
                "projectId": proj_1,
                "title": "旧版进场报验单",
                "category": "施工资料",
                "fileName": "legacy-doc.pdf",
                "fileType": "pdf",
                "pageCount": 2,
                "amount": "",
                "submissionStatus": "已确认",
                "createdAt": "2025-11-19 10:00",
                "note": "",
            }
        ],
        "projectFinancialRecords": [
            {
                "id": fin_1,
                "projectId": proj_1,
                "date": "2025-11-19 11:00",
                "direction": "收入",
                "category": "收款",
                "amount": "12500.50",
                "counterparty": "旧版业主方",
                "invoiceNumber": "OLD-001",
                "linkedDocumentId": doc_1,
                "status": "正式",
                "dueDate": "",
                "reminderStatus": "不提醒",
                "note": "旧版单数linkedDocumentId字段",
            }
        ],
        "projectDrawings": [
            {
                "id": drawing_1,
                "projectId": proj_1,
                "name": "旧版厂房平面图",
                "fileName": "legacy-plan.pdf",
                "fileType": "pdf",
                "importedAt": "2025-11-19 08:45",
                "futureDrawingMetadata": {"atlas": 2},
            }
        ],
        "dailyLogs": [
            {
                "id": log_1,
                "date": "2025-11-20 14:20",
                "weather": "阴",
                "content": "旧版单图日志记录",
                "workers": "4",
                "photoFileName": "legacy-photo.jpg",
                "projectId": proj_1,
            }
        ],
        "quickNotes": [
            {
                "id": note_1,
                "title": "旧版随手记",
                "content": "缺少updatedAt字段时回退到createdAt",
                "projectId": proj_1,
                "createdAt": "2025-11-20 14:25",
            }
        ],
        "constructionMethods": [
            {
                "id": method_1,
                "title": "旧版墙面开槽工艺",
                "trade": "水电",
                "publishStatus": "已发布",
                "tutorialTextSize": "large",
                "steps": "1. 弹线定位\n2. 切割机开槽",
                "qualityStandard": "横平竖直\n深度一致",
                "safetyNotes": "1. 佩戴护目镜及防尘口罩",
                "updatedAt": "2025-11-20 14:00",
            }
        ],
        "paymentRecords": [
            {
                "projectId": proj_1,
                "date": "2025-11-18",
                "amount": "5000",
                "method": "bankTransfer",
                "note": "v1遗留数组，v2/v3解码应安全忽略",
                "isInvoiced": False,
            }
        ],
    }

    files = [
        ("files/photos/legacy-photo.jpg", make_minimal_jpeg(0x22)),
        ("files/drawings/legacy-plan.pdf", make_minimal_pdf("LEGACY-PLAN")),
        ("files/project-documents/legacy-doc.pdf", make_minimal_pdf("LEGACY-DOC")),
    ]
    raw_files_bytes = sum(len(data) for _, data in files)

    manifest_bytes = encode_json(manifest)
    metadata_bytes = encode_json(snapshot)
    readme_bytes = make_readme(2, "1.0.0", "50", exported_at, len(files), len(metadata_bytes), raw_files_bytes)

    write_deterministic_zip(
        FIXTURES_DIR / "v2-legacy-golden.zip",
        [
            ("manifest.json", manifest_bytes),
            ("data/backup.json", metadata_bytes),
            *files,
            ("README.txt", readme_bytes),
        ],
    )


def build_restore_previews() -> None:
    """Readable archives that must never be offered for full replacement."""
    with zipfile.ZipFile(FIXTURES_DIR / "v3-full-golden.zip") as full:
        entries = [(name, full.read(name)) for name in full.namelist()]
        material = json.loads(full.read("data/backup.json"))["materialItems"][0]
    write_deterministic_zip(
        FIXTURES_DIR / "v3-missing-original.zip",
        [(name, data) for name, data in entries if name != "files/photos/photo-001.jpg"],
    )
    with zipfile.ZipFile(FIXTURES_DIR / "v3-minimal-empty.zip") as empty:
        manifest = json.loads(empty.read("manifest.json"))
        snapshot = json.loads(empty.read("data/backup.json"))
    manifest["cloudBackupScope"] = "partial"
    material.pop("projectId")
    snapshot["materialItems"] = [material]
    metadata = encode_json(snapshot)
    readme = make_readme(3, manifest["appVersion"], manifest["appBuild"], manifest["exportedAt"],
                         0, len(metadata), 0)
    write_deterministic_zip(
        FIXTURES_DIR / "v3-partial.zip",
        [("manifest.json", encode_json(manifest)), ("data/backup.json", metadata), ("README.txt", readme)],
    )


def main() -> None:
    build_v3_minimal_empty()
    build_v3_cad()
    build_v3_full_golden()
    build_v2_legacy_golden()
    build_restore_previews()
    print("Generated fixtures in", FIXTURES_DIR)


if __name__ == "__main__":
    main()
