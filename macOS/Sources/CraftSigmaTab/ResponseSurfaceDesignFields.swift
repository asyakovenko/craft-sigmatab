import SigmaCore
import SwiftUI

struct ResponseSurfaceDesignFields: View {
    struct FactorInput: Sendable {
        enum LevelType: Hashable, Sendable { case continuous, categoryNumber, categoryText }
        var name: String
        var low = "-1"
        var high = "1"
        var levelType = LevelType.continuous
    }

    struct Form: Sendable {
        var kind: ResponseSurfaceAnalysis.Kind = .centralComposite
        var count = 3
        var categoricalCount = 0
        var factors = DefinitiveScreeningDesign.factorNames.map { FactorInput(name: $0) }
        var categorical = TwoLevelFactorial.letters.map {
            GeneralFactorialDesignFields.FactorInput(name: $0, levels: "1\n2", isText: true)
        }
        var fraction = 1
        var blocks = 1
        var screeningBlocks = "1"
        var centers = ""
        var axialCenters = ""
        var alpha = ""
        var inscribed = false
        var replicates = "1"
        var blockOnReplicates = false
        var randomize = true
        var seed = ""

        mutating func selectDefaults() {
            if kind == .definitiveScreening { return }
            let available = kind == .boxBehnken ? ResponseSurfaceDesign.boxBehnkenCounts : Array(2...10)
            if !available.contains(count) { count = 3 }
            let fractions = ResponseSurfaceDesign.fractions(for: count)
            if !fractions.contains(fraction) { fraction = fractions.first ?? 1 }
            let allowed = ResponseSurfaceDesign.blockChoices(kind: kind, count: count, fraction: fraction)
            if !allowed.contains(blocks) { blocks = 1 }
            categoricalCount = min(categoricalCount, 15 - count)
        }

        func plan() throws -> ResponseSurfaceDesign.Plan {
            let parser = ReliabilityDistributionIDFields.Form()
            let error = SigmaError.invalid("Введите числовые уровни, целые числа центральных точек и повторов.")
            func whole(_ field: String) throws -> Int? {
                let value = field.trimmingCharacters(in: .whitespaces)
                if value.isEmpty { return nil }
                guard let number = Int(value) else { throw error }
                return number
            }
            let selected = factors.prefix(count)
            let continuous = try selected.map { factor in
                if kind == .definitiveScreening, factor.levelType == .categoryText {
                    return TwoLevelFactorial.Factor(factor.name, low: .text(factor.low), high: .text(factor.high))
                }
                guard let low = try parser.number(factor.low), let high = try parser.number(factor.high) else { throw error }
                return TwoLevelFactorial.Factor(factor.name, low: .number(low), high: .number(high))
            }
            var options = ResponseSurfaceDesign.Options(kind: kind, factors: continuous)
            if kind == .definitiveScreening {
                options.screeningCategoricalIndices = Set(selected.indices.filter { selected[$0].levelType != .continuous })
            }
            let categoricalInputs = categorical.dropFirst(count).prefix(categoricalCount)
            options.categorical = try categoricalInputs.map { factor in
                let levels = try factor.levels.split(whereSeparator: \.isNewline).map { row -> Cell in
                    let value = row.trimmingCharacters(in: .whitespaces)
                    if factor.isText { return .text(value) }
                    guard let number = try parser.number(value) else { throw error }
                    return .number(number)
                }
                return GeneralFactorialDesign.Factor(factor.name, levels: levels)
            }
            options.blocks = kind == .definitiveScreening ? try whole(screeningBlocks) ?? 1 : blocks
            options.replicates = try whole(replicates) ?? 1
            options.centerPoints = try whole(centers)
            options.blockOnReplicates = blockOnReplicates
            options.randomize = randomize
            if randomize { options.seed = try whole(seed) }
            if kind == .centralComposite {
                options.fraction = fraction
                options.alpha = try parser.number(alpha)
                options.inscribed = inscribed
                if blocks > 1 { options.axialCenterPoints = try whole(axialCenters) }
            }
            return try ResponseSurfaceDesign.make(options)
        }
    }

    @Binding var form: Form

    var body: some View {
        if form.kind != .definitiveScreening {
            Picker("Вид плана", selection: $form.kind) {
                Text("Центральный композиционный").tag(ResponseSurfaceAnalysis.Kind.centralComposite)
                Text("Бокса — Бенкена").tag(ResponseSurfaceAnalysis.Kind.boxBehnken)
            }
            .onChange(of: form.kind) { _, _ in form.selectDefaults() }
            .onChange(of: form.fraction) { _, _ in form.selectDefaults() }
        }
        Picker(form.kind == .definitiveScreening ? "Факторы" : "Непрерывные факторы", selection: $form.count) {
            ForEach(continuousCounts, id: \.self) { Text(String($0)).tag($0) }
        }
        .onChange(of: form.count) { _, _ in form.selectDefaults() }
        if form.kind != .definitiveScreening {
            Picker("Категориальные факторы", selection: $form.categoricalCount) {
                ForEach(0...(15 - form.count), id: \.self) { Text(String($0)).tag($0) }
            }
        }
        if form.kind == .centralComposite {
            Picker("Факторная часть", selection: $form.fraction) {
                ForEach(ResponseSurfaceDesign.fractions(for: form.count), id: \.self) {
                    Text($0 == 1 ? "Полная" : "1/\($0)").tag($0)
                }
            }
        }
        let choices = ResponseSurfaceDesign.blockChoices(kind: form.kind, count: form.count, fraction: form.fraction)
        if choices.count > 1 {
            Picker("Блоки", selection: $form.blocks) {
                ForEach(choices, id: \.self) { Text(String($0)).tag($0) }
            }
        }
        DisclosureGroup("Параметры опытов") {
            let separateAxial = form.kind == .centralComposite && form.blocks > 1
            if form.kind == .definitiveScreening {
                if !form.blockOnReplicates { TextField("Блоки", text: $form.screeningBlocks) }
            } else {
                TextField(separateAxial ? "Центральные точки в кубе" : "Центральные точки",
                          text: $form.centers, prompt: Text("По умолчанию"))
            }
            if separateAxial {
                TextField("Центральные точки в осевом блоке", text: $form.axialCenters, prompt: Text("По умолчанию"))
            }
            if form.kind == .centralComposite {
                TextField("Расстояние α", text: $form.alpha, prompt: Text("По умолчанию"))
                Toggle("Уровни задают осевые точки", isOn: $form.inscribed)
            }
            TextField("Повторы", text: $form.replicates)
            Toggle("Блокировать по повторам", isOn: $form.blockOnReplicates)
            Toggle("Перемешать порядок опытов", isOn: $form.randomize)
            if form.randomize { TextField("База генератора", text: $form.seed) }
        }
        ForEach(0..<form.count, id: \.self) { index in
            let factor = $form.factors[index]
            DisclosureGroup("Фактор \(form.factors[index].name)") {
                TextField("Имя фактора", text: factor.name)
                if form.kind == .definitiveScreening {
                    Picker("Тип фактора", selection: factor.levelType) {
                        Text("Непрерывный").tag(FactorInput.LevelType.continuous)
                        Text("Категориальный с числами").tag(FactorInput.LevelType.categoryNumber)
                        Text("Категориальный с текстом").tag(FactorInput.LevelType.categoryText)
                    }
                }
                TextField("Низкий уровень", text: factor.low)
                TextField("Высокий уровень", text: factor.high)
            }
        }
        ForEach(form.count..<(form.count + form.categoricalCount), id: \.self) { index in
            let factor = $form.categorical[index]
            DisclosureGroup("Фактор \(form.categorical[index].name)") {
                TextField("Имя фактора", text: factor.name)
                Picker("Тип уровней", selection: factor.isText) {
                    Text("Числа").tag(false)
                    Text("Текст").tag(true)
                }
                TextField("Уровни по одному на строку", text: factor.levels, axis: .vertical).lineLimit(2...6)
            }
        }
    }

    private var continuousCounts: [Int] {
        switch form.kind {
        case .definitiveScreening: Array(2...48)
        case .boxBehnken: ResponseSurfaceDesign.boxBehnkenCounts
        case .centralComposite: Array(2...10)
        }
    }
}
