import Foundation

/// 一次教学会话：从开始教学到被新的选区或输入页替换为止的全部状态。切换会话时整体替换此值。
public struct TeachingSession: Sendable {
    public let source: SourceSnapshot
    package var review: (topic: Topic, recorded: Bool)?
    package var supportsContext: Bool { source.processID != nil && review == nil }
    /// 上下文读取完成前为 nil。
    public var context: CapturedContext?
    /// 读取上下文后建立。重试沿用已有快照，尚未建立时重新读取上下文。
    public var explanation: ExplanationSession?
    public private(set) var result = TeachingResult()
    /// 尚未提交的流式预览。
    public var live = TeachingResult()
    public var navigation = TeachingNavigation()
    /// 手动展开的知识点讲解。
    public private(set) var extraLessons: [String: Lesson] = [:]
    private var collected: [String: DiscoveredTopic] = [:]
    public private(set) var followups: [TeachingFollowUp.Turn] = []
    public var cacheMessage: String?
    private var historyDeleted = false

    public init(source: SourceSnapshot) {
        self.source = source
    }

    public init(history entry: TeachingHistoryEntry, knowledge: KnowledgeData) throws {
        self.init(source: SourceSnapshot(text: entry.source, origin: .manual))
        context = CapturedContext(origin: .disabled, prompt: nil, lines: nil)
        explanation = try ExplanationSession(source: source, knowledge: knowledge, id: entry.id, languageHint: entry.language)
        result = entry.result
    }

    public var overview: String? { live.overview ?? result.overview }
    public var warnings: String? { live.warnings ?? result.warnings }

    package var pendingDiscoveries: [DiscoveredTopic] {
        result.topics?.discovered.filter { collected[$0.id] != $0 } ?? []
    }

    package mutating func recordCollection(_ candidate: DiscoveredTopic) {
        collected[candidate.id] = candidate
    }

    /// 语法分区提交前展示流式卡片，提交后以结果为准。
    public var visibleLessons: [Lesson] {
        if result.completedSections.contains(.syntax) || live.lessons.isEmpty { return result.lessons }
        return live.lessons
    }

    public func missingPartitions(for mode: TeachingMode) -> [TeachingPartition] {
        mode.partitions.filter { !result.isComplete($0) }
    }

    public var hasCompleteTeaching: Bool {
        result.isComplete(.overview) || result.isComplete(.syntax)
    }

    public func retryTitle(in mode: TeachingMode) -> String {
        let missing = missingPartitions(for: mode)
        if missing.isEmpty { return "重新生成" }
        return missing.count == mode.partitions.count ? "重试" : "继续生成"
    }

    /// 纯文本没有可复用的分区，重试时也要绕过缓存。
    public func regenerates(in mode: TeachingMode) -> Bool {
        (result.status == .unstructured && !hasCompleteTeaching) || missingPartitions(for: mode).isEmpty
    }

    /// 当前模式的教学完整后才为原文合成注释代码。
    public func annotation(in mode: TeachingMode) -> AnnotationOutput? {
        guard result.status == .structured, missingPartitions(for: mode).isEmpty,
              source.text.count <= PromptBuilder.maximumSourceLength, let explanation
        else { return nil }
        return AnnotationComposer.compose(
            source: source.text, language: explanation.detected.language, mode: mode, result: result
        )
    }

    /// 已读懂或已熟悉、但本次讲解未展开的知识点。
    public func unexpandedTopicIDs(in topics: TopicMatches) -> [String] {
        guard let explanation else { return [] }
        let expandedIDs = Set(result.lessons.map(\.id))
        return topics.matchedIDs.filter { id in
            let familiarity = explanation.teachingFamiliarity(for: id)
            return !expandedIDs.contains(id) && (familiarity == .understood || familiarity == .familiar)
        }
    }

    public mutating func merge(_ incoming: TeachingResult) {
        result.merge(incoming)
    }

    /// 重新生成前丢弃已有教学；保留卡片位置、追问和上下文。
    public mutating func discardResult() {
        result = TeachingResult()
        collected.removeAll()
        extraLessons = [:]
    }

    public mutating func restorePreviousResult(from previous: Self) -> Bool {
        guard let explanation, explanation.id == previous.explanation?.id else { return false }
        result = previous.result
        live = previous.live
        navigation = previous.navigation
        extraLessons = previous.extraLessons
        collected = previous.collected
        cacheMessage = previous.cacheMessage
        return true
    }

    /// 返回 false 表示服务未返回该知识点的讲解。
    public mutating func recordExpansion(of topicID: String, from response: TeachingResult) -> Bool {
        guard let lesson = response.lessons.first(where: { $0.topicID == topicID }) else { return false }
        extraLessons[topicID] = lesson
        return true
    }

    /// 追问附带对应知识点的讲解，未指定或找不到时附带整体逻辑。
    public func followUp(_ question: String, topicID: String?) -> TeachingFollowUp {
        let related = topicID.flatMap { id in
            result.lessons.first(where: { $0.topicID == id })?.body ?? extraLessons[id]?.body
        } ?? result.overview
        return TeachingFollowUp(question: question, topicID: topicID, relatedExplanation: related, recentTurns: followups)
    }

    /// 返回 false 表示服务未返回可用的回答。
    public mutating func recordFollowUp(_ question: String, response: TeachingResult) -> Bool {
        guard let answer = response.followup ?? response.markdownFallback, !answer.isEmpty else { return false }
        followups.append(.init(question: question, answer: answer))
        return true
    }

    public mutating func clearFollowUps() {
        followups.removeAll()
    }

    public mutating func restoreFollowUps(_ turns: [TeachingFollowUp.Turn]) {
        followups = turns
    }

    /// 删除成功后保留可见讲解，后续补齐和重新生成都不能复活该记录。
    package mutating func invalidateHistory(id: UUID? = nil) {
        if id == nil || id == explanation?.id { historyDeleted = true }
    }

    /// 切换模式后，会话可能仍显示上次中断的内容。历史只保留完整的主分区。
    public func historyEntry() -> TeachingHistoryEntry? {
        guard !historyDeleted, let explanation, result.status == .structured else { return nil }
        var saved = TeachingResult()
        for partition in TeachingMode.logicAndSyntax.partitions {
            if let complete = result.partition(partition) { saved.merge(complete) }
        }
        guard !saved.completedSections.isEmpty else { return nil }
        if result.completedSections.contains(.warnings) { saved.completedSections.insert(.warnings) }
        return TeachingHistoryEntry(
            id: explanation.id, source: source.text, language: explanation.detected.languageLabel, result: saved
        )
    }

    // 卡片导航始终作用于当前可见的卡片。

    public mutating func locate(_ topicID: String) {
        navigation.locate(topicID, in: visibleLessons)
    }

    public mutating func selectSource(at offset: Int, annotation: AnnotationOutput?) -> String? {
        navigation.selectSource(at: offset, annotation: annotation, in: visibleLessons)
    }

    public mutating func moveCard(by offset: Int) -> Bool {
        navigation.moveCard(by: offset, in: visibleLessons)
    }

    public mutating func advanceAfterFamiliarity(from topicID: String, isGenerating: Bool) {
        let lessons = visibleLessons
        if isGenerating && lessons.last?.id == topicID { return }
        navigation.advanceAfterFamiliarity(from: topicID, in: lessons)
    }
}
