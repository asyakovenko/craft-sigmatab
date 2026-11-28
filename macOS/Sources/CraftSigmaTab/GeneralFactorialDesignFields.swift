import SigmaCore
import SwiftUI

struct GeneralFactorialDesignFields: View {
    struct FactorInput: Sendable {
        var name: String
        var levels = "1\n2\n3"
        var isText = false
    }

    struct Form: Sendable {
        var count = 3
        var factors = TwoLevelFactorial.letters.map { FactorInput(name: $0) }
        var replicates = "1"
        var blocked = false
        var randomize = true
        var seed = ""

        func plan(cancellation: () throws -> Void = {}) throws -> GeneralFactorialDesign.Plan {
            guard let repetitions = Int(replicates.trimmingCharacters(in: .whitespaces)) else {
                throw SigmaError.invalid("Введите целое число повторов.")
            }
            let parser = ReliabilityDistributionIDFields.Form()
            let inputs = try factors.prefix(count).map { input in
                let levels = try input.levels.split(whereSeparator: \.isNewline)
                    .map { row -> Cell in
                        let field = row.trimmingCharacters(in: .whitespaces)
                        if input.isText { return .text(field) }
                        guard let number = try parser.number(field) else {
                            throw SigmaError.invalid("Укажите числовые уровни для «\(input.name)».")
                        }
                        return .number(number)
                    }
                return GeneralFactorialDesign.Factor(input.name, levels: levels)
            }
            var options = GeneralFactorialDesign.Options(factors: inputs)
            options.replicates = repetitions
            options.blockOnReplicates = blocked
            options.randomize = randomize
            let seed = seed.trimmingCharacters(in: .whitespaces)
            if randomize && !seed.isEmpty {
                guard let value = Int(seed) else {
                    throw SigmaError.invalid("База генератора должна быть целым числом.")
                }
                options.seed = value
            }
            return try GeneralFactorialDesign.make(options, cancellation: cancellation)
        }
    }

    @Binding var form: Form

    var body: some View {
        Picker("Число факторов", selection: $form.count) {
            ForEach(2...15, id: \.self) { Text(String($0)).tag($0) }
        }
        TextField("Повторы", text: $form.replicates)
        Toggle("Отдельный блок для каждого повтора", isOn: $form.blocked)
        Toggle("Перемешать порядок опытов", isOn: $form.randomize)
        if form.randomize { TextField("База генератора", text: $form.seed) }

        ForEach(0..<form.count, id: \.self) { index in
            let factor = $form.factors[index]
            DisclosureGroup("Фактор \(form.factors[index].name)") {
                TextField("Имя фактора", text: factor.name)
                Picker("Тип уровней", selection: factor.isText) {
                    Text("Числа").tag(false)
                    Text("Текст").tag(true)
                }
                Text("Один уровень на строку").font(.caption).foregroundStyle(.secondary)
                TextField("Уровни", text: factor.levels, axis: .vertical).lineLimit(3...6)
            }
        }
    }
}
