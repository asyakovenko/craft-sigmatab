import SigmaCore
import SwiftUI

struct TwoLevelFactorialFields: View {
    struct FactorInput: Sendable {
        var name: String
        var low = "-1"
        var high = "1"
        var text = false
    }

    struct Form: Sendable {
        let plackettBurman: Bool
        let letters: [String]
        var factors = 4
        var runs = 16
        var inputs: [FactorInput]
        var replicates = "1"
        var blocks = 1
        var centers = "0"
        var randomize = true
        var seed = ""
        var fraction = ""
        var fold = false
        var foldFactors = ""
        var blockGenerators = ""
        var addedFactors = ""
        var blockReplicates = false

        init(plackettBurman: Bool = false) {
            self.plackettBurman = plackettBurman
            let names = plackettBurman ? Array(DefinitiveScreeningDesign.factorNames.prefix(47)) : TwoLevelFactorial.letters
            letters = names
            inputs = names.map { FactorInput(name: $0) }
            if plackettBurman { runs = 12 }
        }

        var runChoices: [Int] {
            if plackettBurman { return PlackettBurman.runChoices(factors: factors).filter { $0 != 8 && $0 != 16 } }
            return TwoLevelFactorial.runChoices(factors: factors)
        }

        var totalFactors: Int {
            if plackettBurman { return factors }
            return factors + ((try? TwoLevelFactorial.additionalGenerators(addedFactors, baseFactors: factors).count) ?? 0)
        }

        var blockChoices: [Int] {
            if plackettBurman || totalFactors > factors { return [1] }
            return TwoLevelFactorial.blockChoices(factors: factors, runs: runs, replicates: Int(replicates) ?? 0)
        }

        func plan(cancellation: () throws -> Void = {}) throws -> TwoLevelFactorial.Plan {
            guard let replicates = Int(replicates.trimmingCharacters(in: .whitespaces)),
                  let centers = Int(centers.trimmingCharacters(in: .whitespaces)) else {
                throw SigmaError.invalid("Введите целые числа для повторов и центральных точек.")
            }
            let parser = ReliabilityDistributionIDFields.Form()
            let generated = try plackettBurman ? [] : TwoLevelFactorial.additionalGenerators(addedFactors, baseFactors: factors)
            let count = factors + generated.count
            let settings = try inputs.prefix(count).map { input -> TwoLevelFactorial.Factor in
                if input.text {
                    return .init(input.name, low: .text(input.low), high: .text(input.high))
                }
                guard let low = try parser.number(input.low), let high = try parser.number(input.high) else {
                    throw SigmaError.invalid("Укажите числовые уровни для «\(input.name)».")
                }
                return .init(input.name, low: .number(low), high: .number(high))
            }
            var request = TwoLevelFactorial.Options(factors: settings, runs: runs)
            request.plackettBurman = plackettBurman
            request.extraGenerators = generated
            request.replicates = replicates
            if plackettBurman {
                guard (1...50).contains(replicates), (0...50).contains(centers) else {
                    throw SigmaError.invalid("Укажите от 1 до 50 повторов и от 0 до 50 центральных точек на повтор.")
                }
                request.centerPoints = centers * replicates
                request.blockCount = blockReplicates ? replicates : 1
            } else {
                request.centerPoints = centers
                request.blockGenerators = blockGenerators.uppercased().split(whereSeparator: \.isWhitespace).map(String.init)
                request.blockCount = request.blockGenerators.isEmpty ? blocks : 1
                let fraction = fraction.trimmingCharacters(in: .whitespaces)
                if runs < (1 << count), !fraction.isEmpty {
                    guard let number = Int(fraction) else { throw SigmaError.invalid("Введите целый номер фракции.") }
                    request.fraction = number
                }
                if runs < (1 << count), fold {
                    request.fold = foldFactors.uppercased().split(whereSeparator: \.isWhitespace).map(String.init)
                }
            }
            request.randomize = randomize
            let seed = seed.trimmingCharacters(in: .whitespaces)
            if randomize && !seed.isEmpty {
                guard let value = UInt64(seed), value > 0 else {
                    throw SigmaError.invalid("База генератора должна быть положительным целым числом.")
                }
                request.seed = value
            }
            return try TwoLevelFactorial.make(request, cancellation: cancellation)
        }
    }

    @Binding var form: Form
    @State private var showFactors = true

    var body: some View {
        Picker("Факторы базового плана", selection: $form.factors) {
            ForEach(2...form.letters.count, id: \.self) { Text(String($0)).tag($0) }
        }
        Picker("Опыты базового плана", selection: $form.runs) {
            ForEach(form.runChoices, id: \.self) { Text(String($0)).tag($0) }
        }
        .onChange(of: form.factors) { _, count in
            let choices = form.runChoices
            if !choices.contains(form.runs), let closest = choices.min(by: { abs($0 - form.runs) < abs($1 - form.runs) }) {
                form.runs = closest
            }
            if !form.plackettBurman, (try? TwoLevelFactorial.additionalGenerators(form.addedFactors, baseFactors: count)) == nil {
                form.addedFactors = ""
            }
        }
        .onChange(of: form.blockChoices) { _, choices in
            if !choices.contains(form.blocks) { form.blocks = 1 }
        }
        TextField("Повторы", text: $form.replicates)
        if form.plackettBurman {
            Toggle("Поместить каждый повтор в отдельный блок", isOn: $form.blockReplicates)
        } else if form.blockGenerators.trimmingCharacters(in: .whitespaces).isEmpty {
            Picker("Блоки", selection: $form.blocks) {
                ForEach(form.blockChoices, id: \.self) { Text(String($0)).tag($0) }
            }
        }
        TextField(form.plackettBurman ? "Центральные точки на повтор" : "Центральные точки на блок", text: $form.centers)
        Toggle("Перемешать порядок опытов", isOn: $form.randomize)
        if form.randomize { TextField("База генератора", text: $form.seed) }

        DisclosureGroup("Факторы и уровни", isExpanded: $showFactors) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(0..<form.totalFactors, id: \.self) { index in
                    let letter = form.letters[index]
                    let factor = $form.inputs[index]
                    LabeledContent(letter) {
                        TextField("Имя фактора", text: factor.name)
                            .accessibilityLabel("Имя фактора \(letter)")
                    }
                    Picker("Уровни \(letter)", selection: factor.text) {
                        Text("Числа").tag(false)
                        Text("Текст").tag(true)
                    }
                    .pickerStyle(.segmented)
                    HStack {
                        TextField("Нижний", text: factor.low)
                            .accessibilityLabel("Нижний уровень \(letter)")
                        TextField("Верхний", text: factor.high)
                            .accessibilityLabel("Верхний уровень \(letter)")
                    }
                }
            }
            .padding(.top, 8)
        }
        if !form.plackettBurman {
            DisclosureGroup("Генераторы, фракция и свёртка") {
                VStack(alignment: .leading, spacing: 9) {
                    if form.factors < 15 {
                        TextField("Дополнительные факторы", text: $form.addedFactors,
                                  prompt: Text("\(TwoLevelFactorial.letters[form.factors])=ABC"))
                    }
                    if form.runs < (1 << form.totalFactors) {
                        TextField("Номер фракции", text: $form.fraction)
                        Toggle("Добавить свёртку", isOn: $form.fold)
                        if form.fold { TextField("Факторы свёртки через пробел", text: $form.foldFactors) }
                    }
                    TextField("Генераторы блоков через пробел", text: $form.blockGenerators)
                }
                .padding(.top, 8)
            }
        }
    }
}
