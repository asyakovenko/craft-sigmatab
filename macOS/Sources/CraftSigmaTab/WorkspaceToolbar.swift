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

    private static let designActions: [Action] = [
        .dialog("modify-design", ModifyDesign.title),
        .dialog("display-design", ModifyDesign.displayTitle)
    ]

    private static func modelDialogs(_ family: String) -> [Action] {
        [.dialog("predict-\(family)", "Прогноз"),
         .dialog("regression-factorial-plots-\(family)", "Факторные графики"),
         .dialog("RMCONTOUR-\(family)", "Контурный график"),
         .dialog("MSURFACE-\(family)", "Поверхность"),
         .dialog("MOVERCONT-\(family)", "Наложенные контуры"),
         .dialog("MMOPT-\(family)", "Оптимизатор отклика")]
    }

    var actions: [Action] {
        switch self {
        case .standard:
            [.command(.open), .command(.save), .command(.printProject), .command(.cut), .command(.copy),
             .command(.paste), .command(.undo), .command(.redo), .command(.reopen), .command(.find),
             .command(.findNext), .command(.stopSession),
             .command(.help), .command(.analysis), .command(.session)]
        case .worksheet:
            [.dialog("assign-column-formula", "Назначить формулу столбцу…"),
             .command(.goToCell), .command(.appendRow), .command(.insertCells), .command(.insertRows), .command(.deleteRows),
             .command(.insertColumn), .command(.moveColumns), .command(.addColumn), .command(.previousBrushed), .command(.nextBrushed),
             .command(.clearCells), .dialog("calculator", "Калькулятор…")]
        case .assistant:
            [.dialog("assistant-msa", AssistantMSA.title),
             .dialog("assistant-capability", AssistantCapability.title),
             .dialog("assistant-graphical-analysis", AssistantGraphicalAnalysis.title),
             .dialog("assistant-hypothesis-tests", AssistantHypothesis.title),
             .dialog("assistant-regression", AssistantRegression.title),
             .dialog("assistant-doe-plan", AssistantDOEPlan.title),
             .dialog("assistant-doe-analysis", AssistantDOEAnalysis.title),
             .dialog("assistant-capability-comparison", AssistantCapabilityComparison.title),
             .dialog("assistant-control-comparison", AssistantControlComparison.title),
             .dialog("assistant-monitoring-charts", AssistantMonitoringCharts.title)]
        case .regression:
            [.analysis(.regression), .analysis(.bestSubsets), .analysis(.continuousLine),
             .dialog("predict-linear", "Прогноз"),
             .dialog("regression-factorial-plots", "Факторные графики"),
             .dialog("RMCONTOUR-linear", "Контурный график"), .dialog("MSURFACE-linear", "Поверхность"),
             .dialog("MOVERCONT", "Наложенные контуры"), .dialog("MMOPT-linear", "Оптимизатор отклика")]
        case .binaryRegression:
            [.analysis(.logistic), .analysis(.binaryLine)] + Self.modelDialogs("binary")
        case .poissonRegression:
            [.analysis(.poisson)] + Self.modelDialogs("poisson")
        case .generalLinearModel:
            [.analysis(.glm), .dialog("compare-glm", "Сравнение средних")] + Self.modelDialogs("glm")
        case .mixedEffects:
            [.analysis(.mixedEffects), .dialog("compare-mixed", "Сравнение средних"),
             .dialog("predict-mixed", "Прогноз"),
             .dialog("factorial-plots-mixed", "Факторные графики")]
        case .screening:
            [.analysis(.definitiveScreeningDesign), .dialog("CDSD", "Определить отсеивающий план"),
             .analysis(.definitiveScreening), .analysis(.binaryDefinitiveScreening),
             .dialog("predict-screening", "Прогноз"),
             .dialog("factorial-plots-screening", "Факторные графики"),
             .dialog("screening-contour", "Контурный график"), .dialog("screening-surface", "Поверхность"),
             .dialog("screening-overlaid-contour", "Наложенные контуры"),
             .dialog("MMOPT-screening", "Оптимизатор отклика")] + Self.designActions
        case .factorial:
            [.analysis(.twoLevelFactorial), .analysis(.generalFactorialDesign),
             .dialog("custom-factorial-design", "Определить план"), .dialog("OPTDES-factorial", "Выбрать оптимальный план"),
             .analysis(.variabilityPreprocessing), .analysis(.factorialAnalysis), .analysis(.binaryFactorialAnalysis),
             .analysis(.variabilityFactorialAnalysis), .dialog("predict-factorial", "Прогноз"), .analysis(.factorialPlots),
             .dialog("factorial-cube", "Кубический график"), .dialog("factorial-contour", "Контурный график"),
             .dialog("factorial-surface", "Поверхность"), .dialog("factorial-overlaid-contour", "Наложенные контуры"),
             .dialog("MMOPT-factorial", "Оптимизатор отклика")] + Self.designActions
        case .responseSurface:
            [.analysis(.responseSurfaceDesign), .dialog("CRSD", "Определить план"),
             .dialog("OPTDES-surface", "Выбрать оптимальный план"), .analysis(.responseSurface),
             .dialog("BRSREG", "Анализ бинарного отклика"),
             .dialog("predict-surface", "Прогноз"),
             .dialog("factorial-plots-response-surface", "Факторные графики"),
             .dialog("response-surface-contour", "Контурный график"),
             .dialog("response-surface-3d", "Поверхность"),
             .dialog("response-surface-overlaid-contour", "Наложенные контуры"),
             .dialog("MMOPT-surface", "Оптимизатор отклика")] + Self.designActions
        case .mixture:
            [.dialog("mixture-design", "Создать план смесей"), .dialog("existing-mixture-design", "Определить план"),
             .dialog("OPTDES", "Выбрать оптимальный план"), .dialog("SIMPLEX", "Симплексный график"),
             .dialog("mixture-factorial-plots", "Факторные графики"),
             .dialog("MIXREG", "Анализ плана смесей"), .dialog("TRACE", "График следов отклика"),
             .dialog("mixture-grid", "Контуры и поверхности смесей"), .dialog("MIXOVER", "Наложенные контуры"),
             .dialog("MROPT", "Оптимизатор отклика")] + Self.designActions
        case .taguchi:
            [.dialog("OADESIGN", "Создать план Тагути"), .dialog("taguchi-custom", "Определить план"),
             .dialog("ROBUST", "Анализ плана Тагути"), .dialog("OAPREDICT", "Прогноз")] + Self.designActions
        }
    }

    // Saved layouts and shortcuts may still reference these former Assistant defaults.
    private static let additionalDialogs: [Action] = [
        .dialog("graph-builder", "Конструктор графиков"),
        .dialog("quick-designs", "План эксперимента")
    ]

    static let actionsByID = Dictionary(
        (allCases.flatMap(\.actions) + additionalDialogs + WorkspaceAnalysisMethod.allCases.map(Action.analysis)).map { ($0.id, $0) },
        uniquingKeysWith: { first, _ in first }
    )
}

struct WorkspaceAnalysisRequest: Equatable {
    let sheetID: Int
    let method: WorkspaceAnalysisMethod
}
