"""Read the observed ZIP/JSON variants of MWX and MPX."""

import json
import re
import stat
from dataclasses import dataclass
from math import isfinite
from pathlib import Path
from typing import Literal
from zipfile import ZIP_DEFLATED, ZIP_STORED, BadZipFile, ZipFile, ZipInfo
from zlib import error as DecompressionError

Cell = float | str | None
Kind = Literal["numeric", "text", "datetime_serial"]

MAX_ARCHIVE_BYTES = 32 * 1024**2
MAX_EXPANDED_BYTES = 64 * 1024**2
MAX_MEMBERS = 2048
NUMERIC_MISSING = 1.23456e30


@dataclass(frozen=True)
class Column:
    id: str
    name: str
    kind: Kind
    values: tuple[Cell, ...]


@dataclass(frozen=True)
class Worksheet:
    name: str
    row_count: int
    columns: tuple[Column, ...]

    def column(self, name: str) -> Column:
        matches = [column for column in self.columns if column.id == name]
        if not matches:
            matches = [column for column in self.columns if column.name == name]
        if len(matches) != 1:
            raise ValueError(f"Column {name!r} is absent or ambiguous. Use a C-number.")
        return matches[0]

    def numeric(self, name: str) -> tuple[float | None, ...]:
        column = self.column(name)
        if column.kind != "numeric":
            raise ValueError(f"Column {name!r} must be numeric.")
        return tuple(None if value is None else float(value) for value in column.values)


@dataclass(frozen=True)
class Workbook:
    sheets: tuple[Worksheet, ...]
    saved_commands: int
    history_entries: int
    unsupported: tuple[str, ...]


def _member_key(name: str) -> str:
    key = name.removeprefix("/").removesuffix("/")
    if any(part in {"", ".", ".."} for part in key.split("/")) or any(
        char in name for char in ("\\", ":", "\0")
    ):
        raise ValueError(f"Unsafe archive path: {name!r}")
    return key


def _inventory(archive: ZipFile) -> dict[str, ZipInfo]:
    members = {}
    entries = archive.infolist()
    if len(entries) > MAX_MEMBERS or sum(entry.file_size for entry in entries) > MAX_EXPANDED_BYTES:
        raise ValueError("Archive exceeds the member count or expanded size limit.")
    seen = set()
    for entry in entries:
        if entry.flag_bits & 1:
            raise ValueError("Encrypted archive members are unsupported.")
        mode = stat.S_IFMT(entry.external_attr >> 16)
        if mode not in (0, stat.S_IFREG, stat.S_IFDIR):
            raise ValueError(f"Unsupported archive entry type: {entry.orig_filename!r}")
        root = entry.orig_filename == "/" and entry.is_dir()
        key = "" if root else _member_key(entry.orig_filename)
        if key in seen:
            raise ValueError(f"Duplicate archive path: {key!r}")
        seen.add(key)
        if not entry.is_dir():
            if entry.compress_type not in (ZIP_STORED, ZIP_DEFLATED):
                raise ValueError("Unsupported archive compression.")
            members[key] = entry
    return members


def _column(item: dict, index: int, row_count: int) -> Column:
    body = item["WorksheetVarBody"]
    column_id = f"C{index}"
    name = body["Name"] or column_id
    if not isinstance(name, str):
        raise ValueError(f"Invalid column name in {column_id}.")
    format_key = body["Format"]["Key"]
    variable = body["VarData"]
    storage = variable["VarDataBody"]
    if (format_key, variable["Data"], storage["ColCt"], storage["CellCt"]) == (0, 0, 0, 0):
        if not any(storage[key] for key in ("HasNumericData", "HasTextData")) and all(
            storage.get(key) is None for key in ("NumericData", "TextData")
        ):
            return Column(column_id, name, "numeric", (None,) * row_count)
    if storage["ColCt"] != 1:
        raise ValueError(f"Unsupported column storage in {column_id}.")
    if (format_key, variable["Data"]) == (3, 2) and storage["HasTextData"] and not storage["HasNumericData"]:
        raw = storage["TextData"]
        if not isinstance(raw, list) or any(not isinstance(value, str) for value in raw):
            raise ValueError(f"Invalid text data in {column_id}.")
        kind: Kind = "text"
        values = tuple(raw)
    elif (format_key, variable["Data"]) in ((1, 1), (2, 1)) and storage["HasNumericData"] and not storage["HasTextData"]:
        raw = storage["NumericData"]
        if not isinstance(raw, list) or any(type(value) not in (int, float) or not isfinite(value) for value in raw):
            raise ValueError(f"Invalid numeric data in {column_id}.")
        kind = "numeric" if format_key == 1 else "datetime_serial"
        values = tuple(None if value == NUMERIC_MISSING else float(value) for value in raw)
    else:
        raise ValueError(f"Unsupported column format in {column_id}.")
    if len(values) != storage["CellCt"] or len(values) > row_count:
        raise ValueError(f"Unexpected cell count in {column_id}.")
    return Column(column_id, name, kind, values + (None,) * (row_count - len(values)))


def _decode(archive: ZipFile, extension: str) -> Workbook:
    members = _inventory(archive)
    used = set()

    def read_json(key: str):
        used.add(key)
        return json.loads(archive.read(members[key]))

    expected = "sheet" if extension == ".mwx" else "project"
    candidates = [key for key in members if key in (f"{expected}_metadata.json", f"{expected}_metadata_20.json")]
    if len(candidates) != 1:
        raise ValueError(f"Expected one recognized {extension.upper()} metadata file.")
    metadata = read_json(candidates[0])
    definitions = [metadata["Worksheet"]] if extension == ".mwx" else metadata["Worksheets"]["Items"]
    if not isinstance(definitions, list):
        raise ValueError("Invalid worksheet list.")
    sheets = []
    unsupported = []
    remaining_cells = 1_000_000
    for item in definitions:
        key = _member_key(item["Uri"] + ".json")
        if not re.fullmatch(r"sheets/[0-9]+/sheet\.json", key) or key in used:
            raise ValueError(f"Unsupported or repeated worksheet reference: {key!r}")
        sheet = read_json(key)
        data = sheet["Data"]
        row_count = sheet["MaxRows_DEP"]
        columns = data["Columns"]
        if type(row_count) is not int or row_count < 0 or not isinstance(columns, list):
            raise ValueError("Invalid worksheet dimensions.")
        remaining_cells -= row_count * max(len(columns), 1)
        if remaining_cells < 0:
            raise ValueError("Workbook exceeds the worksheet cell limit.")
        name = item["Name"]
        if not isinstance(name, str):
            raise ValueError("Invalid worksheet name.")
        native_indices = []
        for column in columns:
            identifier = column.get("VarId") if isinstance(column, dict) else None
            number = identifier.get("VarId") if isinstance(identifier, dict) else None
            if type(number) is not int or not 1 <= number <= 2048 or identifier.get("Variable") != 3:
                break
            native_indices.append(number)
        indices = native_indices if len(set(native_indices)) == len(columns) else range(1, len(columns) + 1)
        sheets.append(Worksheet(name, row_count, tuple(
            _column(column, index, row_count) for column, index in zip(columns, indices, strict=True)
        )))
        if data.get("HasDOE"):
            unsupported.append(f"{name}: DOE design")
        if data.get("FormulaManager", {}).get("SetNodes"):
            unsupported.append(f"{name}: formulas")
        for field in ("Constants", "Matrices", "RegressionModel", "ResponseSurfaceModel",
                      "FactorialModel", "BinaryLogisticModel", "PoissonRegressionModel",
                      "GeneralLinearModel", "StabilityStudyModel", "DefinitiveScreeningModel", "REMLModel"):
            if data.get(field):
                unsupported.append(f"{name}: {field}")

    commands = len(metadata.get("Commands", {}).get("Items", []))
    history = len(metadata.get("History", []))
    if commands:
        unsupported.append(f"Saved command results: {commands}")
    if history:
        unsupported.append(f"Command history entries: {history}")
    if any(model.get("Items") for model in metadata.get("Models", {}).get("Items", [])):
        unsupported.append("Saved project models")
    if metadata.get("Reports", {}).get("Items"):
        unsupported.append("Saved project reports")
    unsupported.extend(sorted(members.keys() - used))
    return Workbook(tuple(sheets), commands, history, tuple(unsupported))


def load_workbook(path: str | Path) -> Workbook:
    """Read local worksheet values and report saved objects outside the supported subset."""
    source = Path(path)
    extension = source.suffix.lower()
    if extension not in (".mwx", ".mpx"):
        raise ValueError("Expected a .mwx or .mpx file.")
    try:
        with source.open("rb") as stream:
            stream.seek(0, 2)
            if stream.tell() > MAX_ARCHIVE_BYTES:
                raise ValueError("Archive exceeds the input size limit.")
            stream.seek(0)
            with ZipFile(stream) as archive:
                return _decode(archive, extension)
    except (BadZipFile, DecompressionError) as error:
        raise ValueError(f"Invalid Minitab archive: {error}") from error
    except (AttributeError, KeyError, UnicodeError, TypeError, OverflowError, RecursionError) as error:
        raise ValueError("Unsupported or invalid Minitab JSON structure.") from error
