"""Run the import and analysis pipeline locally and emit JSON."""

import argparse
import json

from .analysis import describe, normal_capability, one_sample_t, paired_t, two_sample_t
from .worksheet import load_workbook


def _parser():
    parser = argparse.ArgumentParser(description=__doc__)
    subcommands = parser.add_subparsers(dest="command", required=True)
    commands = {
        "inspect": "Show sheets, a row preview, and saved objects outside the supported subset",
        "describe": "Summarize a numeric column",
        "one": "One-sample t-test",
        "paired": "Paired t-test for first minus second",
        "two": "Independent two-sample t-test for first minus second",
        "capability": "Normal capability with pooled c4-corrected within variation",
    }
    for command, help_text in commands.items():
        sub = subcommands.add_parser(command, help=help_text)
        sub.add_argument("file", help="Input .mwx or .mpx file")
        if command == "inspect":
            sub.add_argument("--rows", type=int, default=8, help="Rows shown per sheet")
            continue
        sub.add_argument("column", help="Exact column name or C-number")
        sub.add_argument("--sheet", type=int, help="Sheet number (starting at 1)")
        if command in ("one", "paired", "two"):
            sub.add_argument("--null", type=float, required=command == "one", default=0.0)
            sub.add_argument("--confidence", type=float, default=0.95)
            sub.add_argument("--alternative", choices=("two-sided", "less", "greater"), default="two-sided")
        if command == "paired":
            sub.add_argument("other", help="Second numeric column")
        elif command == "two":
            comparison = sub.add_mutually_exclusive_group(required=True)
            comparison.add_argument("--other", help="Second numeric column")
            comparison.add_argument("--groups", nargs=3, metavar=("COLUMN", "FIRST", "SECOND"),
                                    help="Grouping column and values, in comparison order")
            sub.add_argument("--equal-variance", action="store_true", help="Use pooled variance")
        elif command == "capability":
            sub.add_argument("--subgroup-size", type=int, required=True)
            sub.add_argument("--lsl", type=float, required=True)
            sub.add_argument("--usl", type=float, required=True)
    return parser


def _preview(workbook, rows):
    if rows < 0:
        raise ValueError("The preview size must be nonnegative.")
    return [{
        "sheet": index, "name": sheet.name, "row_count": sheet.row_count,
        "columns": [
            {"id": column.id, "name": column.name, "kind": column.kind}
            for column in sheet.columns
        ],
        "rows": [list(row) for row in zip(*(column.values[:rows] for column in sheet.columns))],
    } for index, sheet in enumerate(workbook.sheets, 1)]


def _grouped(sheet, values, specification):
    column_name, first, second = specification
    column = sheet.column(column_name)
    if column.kind == "datetime_serial":
        raise ValueError("Use a text or numeric grouping column.")
    groups = (float(first), float(second)) if column.kind == "numeric" else (first, second)
    if groups[0] == groups[1]:
        raise ValueError("Choose distinct group values.")
    samples = {group: [] for group in groups}
    excluded = 0
    for value, label in zip(values, column.values, strict=True):
        if label in samples:
            samples[label].append(value)
        else:
            excluded += 1
    return [samples[group] for group in groups], excluded


def _analyze(args, workbook):
    sheet_number = args.sheet
    if sheet_number is None:
        if len(workbook.sheets) != 1:
            raise ValueError("Specify a sheet number with --sheet.")
        sheet_number = 1
    if not 1 <= sheet_number <= len(workbook.sheets):
        raise ValueError("Sheet number is outside the workbook.")
    sheet = workbook.sheets[sheet_number - 1]
    values = sheet.numeric(args.column)
    selection = {"sheet": sheet_number, "column": sheet.column(args.column).id}
    if args.command == "describe":
        result = describe(values)
    elif args.command == "capability":
        result = normal_capability(values, args.subgroup_size, args.lsl, args.usl)
    else:
        options = {"confidence": args.confidence, "alternative": args.alternative}
        if args.command == "one":
            result = one_sample_t(values, args.null, **options)
        elif args.command == "paired":
            selection["other"] = sheet.column(args.other).id
            result = paired_t(values, sheet.numeric(args.other), args.null, **options)
        else:
            if args.groups is not None:
                samples, excluded = _grouped(sheet, values, args.groups)
                selection.update(groups=args.groups, rows_outside_groups=excluded)
            else:
                selection["other"] = sheet.column(args.other).id
                samples = [values, sheet.numeric(args.other)]
            result = two_sample_t(*samples, args.null, equal_variance=args.equal_variance, **options)
    return {"selection": selection, "result": result}


def main():
    parser = _parser()
    args = parser.parse_args()
    try:
        workbook = load_workbook(args.file)
        if args.command == "inspect":
            output = {
                key: value for key, value in vars(workbook).items() if key != "sheets"
            }
            output["sheets"] = _preview(workbook, args.rows)
        else:
            output = _analyze(args, workbook)
            output["unsupported"] = workbook.unsupported
        print(json.dumps(output, ensure_ascii=False, allow_nan=False, indent=2))
    except (OSError, ValueError, ArithmeticError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
