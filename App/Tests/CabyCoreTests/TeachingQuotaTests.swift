import Foundation
import Testing
@testable import CabyCore

@Test func lessonBudgetNeverDropsUnlearnedTopics() throws {
    let unlearned = (1...7).map { "py.new\($0)" }
    let matched = ["py.familiar"] + unlearned + ["py.understood", "py.mastered"]
    let session = try quotaSession(matched, mastery: [
        .init(topicID: "py.new7", state: .overrideUnmastered),
        .init(topicID: "py.understood", state: .understood),
        .init(topicID: "py.familiar", state: .familiar),
        .init(topicID: "py.mastered", state: .directMastered)
    ])
    let result = TeachingResult(
        lessons: matched.map { Lesson(topicID: $0, depth: session.teachingDepth(for: $0) ?? .full) },
        topics: .init(matchedIDs: matched)
    )

    let limited = session.applyingLessonBudget(to: result)
    #expect(limited.lessons.map(\.id) == unlearned)
    #expect(limited.topics?.matchedIDs == matched)
}

@Test func lessonBudgetFillsFromUnderstoodBeforeFamiliar() throws {
    let matched = ["py.familiar1", "py.familiar2", "py.familiar3", "py.new1", "py.understood1", "py.new2", "py.understood2"]
    let session = try quotaSession(matched, mastery: [
        .init(topicID: "py.understood1", state: .understood),
        .init(topicID: "py.understood2", state: .understood),
        .init(topicID: "py.familiar1", state: .familiar),
        .init(topicID: "py.familiar2", state: .familiar),
        .init(topicID: "py.familiar3", state: .familiar)
    ])
    let result = TeachingResult(
        lessons: matched.map { Lesson(topicID: $0, depth: session.teachingDepth(for: $0) ?? .full) },
        topics: .init(matchedIDs: matched)
    )

    let limited = session.applyingLessonBudget(to: result)
    #expect(limited.lessons.map(\.id) == matched.filter { $0 != "py.familiar3" })
    #expect(limited.topics?.matchedIDs == matched)

    let prompt = try session.prompt(for: TeachingMode.syntaxOnly.sections)
    let data = Data(prompt.user.split(separator: "\n")[4].utf8)
    let payload = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(payload["lesson_budget"] as? Int == 6)
    let topics = try #require(payload["catalog"] as? [[String: Any]])
    let levels = Dictionary(uniqueKeysWithValues: topics.compactMap { topic -> (String, String)? in
        guard let id = topic["id"] as? String, let familiarity = topic["familiarity"] as? String else { return nil }
        return (id, familiarity)
    })
    #expect(levels["py.new1"] == "unlearned")
    #expect(levels["py.understood1"] == "understood")
    #expect(levels["py.familiar1"] == "familiar")
}

private func quotaSession(_ ids: [String], mastery: [MasteryRecord]) throws -> ExplanationSession {
    let catalog = Curriculum(
        version: 1, tracks: [.init(id: "python", name: "Python")],
        topics: ids.map { .init(id: $0, trackID: "python", name: $0) }, concepts: [], defaultSyncConceptIDs: []
    )
    var knowledge = KnowledgeData(catalog: catalog)
    knowledge.mastery = mastery
    return try ExplanationSession(source: .init(text: "x = [i for i in items]", origin: .manual), knowledge: knowledge)
}
