import Foundation
import SigmaCore

enum WorkspaceToolbar: Int, CaseIterable, Identifiable {
    case standard
    case worksheet
    case assistant
    case regression
    case binaryRegression
    case poissonRegression
    case generalLinearModel
    case mixedEffects
    case screening
    case factorial
    case responseSurface
    case mixture
    case taguchi

    static let visibilityKey = "sigma.workspaceToolbarVisibility.v1"
    static let defaultVisibility = standard.flag | worksheet.flag
    static let analysisPanels = Array(allCases.dropFirst(2))

    var id: Int { rawValue }

    private var flag: Int { 1 << rawValue }

    func isVisible(in visibility: Int) -> Bool {
        visibility & flag != 0
    }

    func setVisible(_ visible: Bool, in visibility: inout Int) {
        if visible { visibility |= flag } else { visibility &= ~flag }
    }

    var title: String {
        switch self {
        case .standard: "Стандартная"
        case .worksheet: "Лист"
        case .assistant: "Помощник"
        case .regression: "Регрессия"
        case .binaryRegression: "Бинарная логистическая регрессия"
        case .poissonRegression: "Регрессия Пуассона"
        case .generalLinearModel: "Общая линейная модель"
        case .mixedEffects: "Модели со смешанными эффектами"
        case .screening: "Отсеивающие планы"
        case .factorial: "Факторные планы"
        case .responseSurface: "Планы поверхности отклика"
        case .mixture: "Планы смесей"
        case .taguchi: "Планы Тагути"
        }
    }

    enum Action: Hashable, Identifiable {
        case command(WorkspaceToolbarCommand)
        case analysis(WorkspaceAnalysisMethod)
        case dialog(String, String)

        var id: String {
            switch self {
            case .command(let command): "command:\(command.rawValue)"
            case .analysis(let method): "analysis:\(String(describing: method))"
            case .dialog(let name, _): "dialog:\(name)"
            }
        }

        var title: String {
            switch self {
            case .command(let command): command.title
            case .analysis(let method): method.rawValue
            case .dialog(_, let title): title
            }
        }

        var symbol: String {
            switch self {
            case .command(let command): command.symbol
            case .analysis: "chart.xyaxis.line"
            case .dialog: "macwindow"
            }
        }
    }

    var actions: [Action] {
        switch self {
        case .standard:
            [.command(.open), .command(.save), .command(.reopen), .command(.analysis), .command(.session)]
        case .worksheet:
            [.command(.goToCell), .command(.appendRow), .command(.insertRows), .command(.deleteRows),
             .command(.addColumn), .dialog("calculator", "Калькулятор…")]
        case .assistant:
            [.dialog("assistant-msa", AssistantMSA.title), .analysis(.gageRR),
             .dialog("assistant-capability", AssistantCapability.title), .analysis(.capability),
             .dialog("graph-builder", "Конструктор графиков"),
             .analysis(.one), .analysis(.regression), .analysis(.individuals),
             .dialog("quick-designs", "План эксперимента")]
        case .regression:
            [.analysis(.regression), .analysis(.bestSubsets), .analysis(.continuousLine),
             .dialog("regression-factorial-plots", "Факторные графики"),
             .dialog("MOVERCONT", "Наложенные контуры")]
        case .binaryRegression:
            [.analysis(.logistic), .analysis(.binaryLine), .dialog("RMCONTOUR-binary", "Контурный график"),
             .dialog("MSURFACE-binary", "Поверхность"), .dialog("MMOPT-binary", "Оптимизатор отклика")]
        case .poissonRegression:
            [.analysis(.poisson), .dialog("RMCONTOUR-poisson", "Контурный график"),
             .dialog("MSURFACE-poisson", "Поверхность"), .dialog("MMOPT-poisson", "Оптимизатор отклика")]
        case .generalLinearModel:
            [.analysis(.glm), .dialog("regression-factorial-plots-glm", "Факторные графики"),
             .dialog("RMCONTOUR-glm", "Контурный график"), .dialog("MMOPT-glm", "Оптимизатор отклика")]
        case .mixedEffects:
            [.analysis(.mixedEffects), .dialog("factorial-plots-mixed", "Факторные графики")]
        case .screening:
            [.analysis(.definitiveScreeningDesign), .dialog("CDSD", "Определить отсеивающий план"),
             .analysis(.definitiveScreening), .analysis(.binaryDefinitiveScreening),
             .dialog("factorial-plots-screening", "Факторные графики"),
             .dialog("MMOPT-screening", "Оптимизатор отклика")]
        case .factorial:
            [.analysis(.twoLevelFactorial), .analysis(.generalFactorialDesign),
             .analysis(.factorialAnalysis), .analysis(.binaryFactorialAnalysis), .analysis(.factorialPlots),
             .dialog("factorial-cube", "Кубический график"), .dialog("MMOPT-factorial", "Оптимизатор отклика")]
        case .responseSurface:
            [.analysis(.responseSurfaceDesign), .dialog("CRSD", "Определить план"),
             .analysis(.responseSurface), .dialog("factorial-plots-response-surface", "Факторные графики"),
             .dialog("response-surface-overlaid-contour", "Наложенные контуры")]
        case .mixture:
            [.dialog("mixture-design", "Создать план смесей"), .dialog("existing-mixture-design", "Определить план"),
             .dialog("MIXREG", "Анализ плана смесей"), .dialog("TRACE", "График следов отклика"),
             .dialog("MROPT", "Оптимизатор отклика")]
        case .taguchi:
            [.dialog("OADESIGN", "Создать план Тагути"), .dialog("taguchi-custom", "Определить план"),
             .dialog("ROBUST", "Анализ плана Тагути"), .dialog("OAPREDICT", "Прогноз")]
        }
    }

    static let actionsByID = Dictionary(
        (allCases.flatMap(\.actions) + WorkspaceAnalysisMethod.allCases.map(Action.analysis)).map { ($0.id, $0) },
        uniquingKeysWith: { first, _ in first }
    )
}

struct WorkspaceAnalysisRequest: Equatable {
    let sheetID: Int
    let method: WorkspaceAnalysisMethod
}
