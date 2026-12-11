#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
download_and_build_cities_db.py
================================
سكربت بناء وتوليد قاعدة بيانات المواقع الهرمية (الدول -> المحافظات -> المناطق)
مع فلترة التكرارات وضمان استيعاب حتى 15 منطقة فريدة لكل محافظة بدقة عالية.
"""

from __future__ import annotations

import csv
import gzip
import json
import sqlite3
import sys
from io import BytesIO, StringIO
from pathlib import Path

try:
    import requests
except ImportError:
    print("يرجى تثبيت requests: pip install requests", file=sys.stderr)
    raise

BASE_DIR = Path(__file__).resolve().parent.parent
DATA_DIR = BASE_DIR / "assets" / "data"
DB_PATH = DATA_DIR / "cities.db"

COUNTRIES_CSV_URL = "https://raw.githubusercontent.com/dr5hn/countries-states-cities-database/master/csv/countries.csv"
STATES_CSV_URL = "https://raw.githubusercontent.com/dr5hn/countries-states-cities-database/master/csv/states.csv"
CITIES_GZ_URL = "https://github.com/dr5hn/countries-states-cities-database/releases/latest/download/json-cities.json.gz"

ARAB_COUNTRY_CODES = {
    "SY", "EG", "SA", "JO", "LB", "PS", "IQ", "AE", "KW", "QA",
    "BH", "OM", "YE", "DZ", "MA", "TN", "LY", "SD", "MR", "SO",
    "DJ", "KM"
}

ARABIC_COUNTRIES = {
    "SY": "سوريا", "EG": "مصر", "SA": "المملكة العربية السعودية", "JO": "الأردن",
    "LB": "لبنان", "PS": "فلسطين", "IQ": "العراق", "AE": "الإمارات العربية المتحدة",
    "KW": "الكويت", "QA": "قطر", "BH": "البحرين", "OM": "عُمان", "YE": "اليمن",
    "DZ": "الجزائر", "MA": "المغرب", "TN": "تونس", "LY": "ليبيا", "SD": "السودان",
    "MR": "موريتانيا", "SO": "الصومال", "DJ": "جيبوتي", "KM": "جزر القمر",
    "FR": "فرنسا", "DE": "ألمانيا", "GB": "المملكة المتحدة", "IT": "إيطاليا",
    "ES": "إسبانيا", "TR": "تركيا", "RU": "روسيا", "NL": "هولندا", "BE": "بلجيكا",
    "CH": "سويسرا", "AT": "النمسا", "SE": "السويد", "NO": "النرويج", "DK": "الدنمارك",
    "FI": "فنلندا", "PL": "بولندا", "PT": "البرتغال", "GR": "اليونان", "RO": "رومانيا",
    "UA": "أوكرانيا", "BA": "البوسنة والهرسك", "AL": "ألبانيا", "CY": "قبرص",
    "US": "الولايات المتحدة", "CA": "كندا", "BR": "البرازيل", "AR": "الأرجنتين",
    "MX": "المكسيك", "CN": "الصين", "JP": "اليابان", "KR": "كوريا الجنوبية",
    "IN": "الهند", "PK": "باكستان", "AF": "أفغانستان", "IR": "إيران", "ID": "إندونيسيا",
    "MY": "ماليزيا", "SG": "سنغافورة", "TH": "تايلاند", "AU": "أستراليا", "NZ": "نيوزيلندا",
    "ZA": "جنوب أفريقيا", "AZ": "أذربيجان", "UZ": "أوزبكستان", "KZ": "كازاخستان"
}

ARABIC_SPECIAL_NAMES = {
    # محافظات سورية
    "Damascus": "دمشق", "Rif Dimashq": "ريف دمشق", "Aleppo": "حلب", "Homs": "حمص",
    "Hama": "حماة", "Latakia": "اللاذقية", "Tartus": "طرطوس", "Idlib": "إدلب",
    "Daraa": "درعا", "As-Suwayda": "السويداء", "Deir ez-Zor": "دير الزور",
    "Raqqa": "الرقة", "Al-Hasakah": "الحسكة", "Quneitra": "القنيطرة",
    # مدن سورية
    "Azaz": "إعزاز", "Safita": "صافيتا", "Dael": "داعل", "Suran": "صوران",
    "Artouz": "عرطوز", "Qatana": "قطنا", "Darayya": "داريا", "Douma": "دوما", "Zabadani": "الزبداني",
    "Jableh": "جبلة", "Baniyas": "بانياس", "Qamishli": "القامشلي", "Palmyra": "تدمر", "Al-Bab": "الباب",
    # محافظات مصرية
    "Cairo": "القاهرة", "Giza": "الجيزة", "Alexandria": "الإسكندرية", "Dakahlia": "الدقهلية",
    "Red Sea": "البحر الأحمر", "Beheira": "البحيرة", "Faiyum": "الفيوم", "Gharbia": "الغربية",
    "Ismailia": "الإسماعيلية", "Monufia": "المنوفية", "Minya": "المنيا", "Qalyubia": "القليوبية",
    "New Valley": "الوادي الجديد", "Suez": "السويس", "Aswan": "أسوان", "Asyut": "أسيوط",
    "Beni Suef": "بني سويف", "Port Said": "بور سعيد", "Damietta": "دمياط", "South Sinai": "جنوب سيناء",
    "North Sinai": "شمال سيناء", "Sohag": "سوهاج", "Qena": "قنا", "Kafr El Sheikh": "كفر الشيخ",
    "Matrouh": "مطروح", "Luxor": "الأقصر",
    # مناطق سعودية
    "Riyadh": "الرياض", "Makkah": "مكة المكرمة", "Madinah": "المدينة المنورة",
    "Eastern Province": "المنطقة الشرقية", "Al-Qassim": "القصيم", "Asir": "عسير",
    "Tabuk": "تبوك", "Hail": "حائل", "Northern Borders": "الحدود الشمالية",
    "Jazan": "جازان", "Najran": "نجران", "Al Bahah": "الباحة", "Al Jawf": "الجوف",
}


def clean_ar_name(name_en: str, raw_ar: str | None, native: str | None, is_arab: bool) -> str:
    if name_en in ARABIC_SPECIAL_NAMES:
        return ARABIC_SPECIAL_NAMES[name_en]
    if raw_ar and any('\u0600' <= c <= '\u06FF' for c in raw_ar):
        return raw_ar
    if is_arab and native and any('\u0600' <= c <= '\u06FF' for c in native):
        return native
    return name_en


def main() -> None:
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    if DB_PATH.exists():
        DB_PATH.unlink()

    # 1. تحميل الدول
    print("[hierarchy-db-builder] الخطوة 1/4: معالجة الدول...", flush=True)
    try:
        resp_c = requests.get(COUNTRIES_CSV_URL, timeout=30)
        resp_c.raise_for_status()
        reader_c = csv.DictReader(StringIO(resp_c.text))
        countries_map = {}
        for row in reader_c:
            cid = str(row.get("id") or "")
            code = row.get("iso2", "")
            name_en = row.get("name", "")
            name_ar = ARABIC_COUNTRIES.get(code) or row.get("translations_ar") or name_en
            countries_map[cid] = {
                "code": code,
                "name_en": name_en,
                "name_ar": name_ar
            }
    except Exception as e:
        print(f"خطأ أثناء تحميل الدول: {e}", flush=True)
        return

    # 2. تحميل المحافظات
    print("[hierarchy-db-builder] الخطوة 2/4: معالجة المحافظات...", flush=True)
    try:
        resp_s = requests.get(STATES_CSV_URL, timeout=45)
        resp_s.raise_for_status()
        reader_s = csv.DictReader(StringIO(resp_s.text))
        states_raw = list(reader_s)
    except Exception as e:
        print(f"خطأ أثناء تحميل المحافظات: {e}", flush=True)
        return

    # 3. تحميل المدن
    print("[hierarchy-db-builder] الخطوة 3/4: معالجة وتصفية المدن...", flush=True)
    try:
        resp_cities = requests.get(CITIES_GZ_URL, timeout=120)
        resp_cities.raise_for_status()
        with gzip.GzipFile(fileobj=BytesIO(resp_cities.content)) as gz:
            cities_raw = json.loads(gz.read().decode("utf-8"))
    except Exception as e:
        print(f"خطأ أثناء تحميل المدن: {e}", flush=True)
        return

    print("[hierarchy-db-builder] الخطوة 4/4: إنشاء وضغط قاعدة البيانات SQLite...", flush=True)
    conn = sqlite3.connect(DB_PATH)
    cur = conn.cursor()

    cur.execute("PRAGMA page_size = 4096")

    cur.execute("""
        CREATE TABLE states (
            id           INTEGER PRIMARY KEY,
            name_ar      TEXT NOT NULL,
            name_en      TEXT NOT NULL,
            country_code TEXT NOT NULL,
            country_ar   TEXT NOT NULL,
            country_en   TEXT NOT NULL,
            latitude     REAL,
            longitude    REAL
        )
    """)

    cur.execute("""
        CREATE TABLE cities (
            id           INTEGER PRIMARY KEY,
            name_ar      TEXT NOT NULL,
            name_en      TEXT NOT NULL,
            state_id     INTEGER NOT NULL,
            country_code TEXT NOT NULL,
            country_ar   TEXT NOT NULL,
            country_en   TEXT NOT NULL,
            latitude     REAL NOT NULL,
            longitude    REAL NOT NULL,
            FOREIGN KEY (state_id) REFERENCES states(id)
        )
    """)

    valid_state_ids = {}
    states_rows = []

    for s in states_raw:
        cid = str(s.get("country_id") or "")
        cinfo = countries_map.get(cid)
        if not cinfo:
            continue

        code = cinfo["code"]
        is_arab = code in ARAB_COUNTRY_CODES
        name_en = str(s.get("name") or "").strip()
        if not name_en:
            continue

        name_ar = clean_ar_name(name_en, None, s.get("native"), is_arab)
        state_id = int(s.get("id"))
        valid_state_ids[state_id] = (name_ar, name_en, code, cinfo["name_ar"], cinfo["name_en"])

        try:
            lat = float(s.get("latitude") or 0.0)
            lng = float(s.get("longitude") or 0.0)
        except (ValueError, TypeError):
            lat, lng = 0.0, 0.0

        states_rows.append((
            state_id,
            name_ar,
            name_en,
            code,
            cinfo["name_ar"],
            cinfo["name_en"],
            lat,
            lng
        ))

    cur.executemany("""
        INSERT INTO states (id, name_ar, name_en, country_code, country_ar, country_en, latitude, longitude)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
    """, states_rows)

    # تجميع المدن حسب المحافظة
    cities_by_state = {}
    for city in cities_raw:
        state_id = city.get("state_id")
        if state_id not in valid_state_ids:
            continue

        pop = 0
        try:
            pop = int(city.get("population") or 0)
        except (ValueError, TypeError):
            pop = 0

        cities_by_state.setdefault(state_id, []).append((pop, city))

    cities_rows = []
    city_id_counter = 1

    # اختيار أهم 10 إلى 15 منطقة فريدة بدون أي تكرار
    for state_id, s_info in valid_state_ids.items():
        s_name_ar, s_name_en, code, c_ar, c_en = s_info
        is_arab = code in ARAB_COUNTRY_CODES
        items = cities_by_state.get(state_id, [])

        seen_names = set()
        count_for_state = 0

        if items:
            # ترتيب تنازلي حسب السكان
            items.sort(key=lambda x: x[0], reverse=True)

            for item in items:
                city = item[1]
                name_en = str(city.get("name") or "").strip()
                if not name_en:
                    continue

                translations = city.get("translations")
                trans_dict = translations if isinstance(translations, dict) else {}
                trans_ar = trans_dict.get("ar")

                if is_arab:
                    name_ar = clean_ar_name(name_en, trans_ar, city.get("native"), True)
                else:
                    name_ar = clean_ar_name(name_en, trans_ar, None, False)

                # منع التكرار بالاسم العربي أو الإنجليزي
                norm_key = f"{name_ar.strip().lower()}_{name_en.strip().lower()}"
                if norm_key in seen_names or name_ar.strip().lower() in seen_names:
                    continue

                try:
                    lat = float(city.get("latitude"))
                    lng = float(city.get("longitude"))
                except (ValueError, TypeError):
                    continue

                seen_names.add(norm_key)
                seen_names.add(name_ar.strip().lower())

                cities_rows.append((
                    city_id_counter,
                    name_ar,
                    name_en,
                    state_id,
                    code,
                    c_ar,
                    c_en,
                    lat,
                    lng
                ))
                city_id_counter += 1
                count_for_state += 1

                # التوقف عند بلوغ الحد الأقصى (15 منطقة فريدة)
                if count_for_state >= 15:
                    break

    cur.executemany("""
        INSERT INTO cities (id, name_ar, name_en, state_id, country_code, country_ar, country_en, latitude, longitude)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
    """, cities_rows)

    cur.execute("CREATE INDEX idx_states_country ON states(country_code, country_ar, country_en)")
    cur.execute("CREATE INDEX idx_cities_state ON cities(state_id)")
    cur.execute("CREATE INDEX idx_cities_names ON cities(name_ar, name_en)")

    conn.commit()
    conn.isolation_level = None
    conn.execute("VACUUM")
    conn.close()

    db_size_mb = DB_PATH.stat().st_size / (1024 * 1024)
    print(f"[hierarchy-db-builder] تم بنجاح! ({len(states_rows)} محافظة و {len(cities_rows)} منطقة فريدة بدون تكرار) بحجم: {db_size_mb:.2f} MB فقط ✅", flush=True)


if __name__ == "__main__":
    main()
