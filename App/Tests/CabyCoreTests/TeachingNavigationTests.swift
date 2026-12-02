import Foundation
import Testing
import CabyCore

@Test func sourceClicksDistinguishUniqueOverlapAndMiss() {
    let assignment = SourceSpan(location: 2, length: 5, startLine: 1, endLine: 1)
    let expression = SourceSpan(location: 4, length: 2, startLine: 1, endLine: 1)
    let lessons = [
        Lesson(topicID: "assignment", depth: .full, spans: [assignment]),
        Lesson(topicID: "expression", depth: .full, spans: [expression]),
    ]
    var navigation = TeachingNavigation()

    #expect(navigation.selectSource(at: 2, annotation: nil, in: lessons) == "assignment")
    #expect(navigation.cardTopicID == "assignment")
    #expect(navigation.highlightedRanges(annotation: nil) == [assignment.nsRange])

    #expect(navigation.selectSource(at: 4, annotation: nil, in: lessons) == nil)
    #expect(navigation.selectedTopicIDs == ["assignment", "expression"])
    #expect(navigation.selectedSpans.isEmpty)
    #expect(navigation.cardTopicID == "assignment")

    navigation.locate("expression", in: lessons)
    #expect(navigation.selectedTopicIDs == ["expression"])
    #expect(navigation.selectedSpans == [expression])
    #expect(navigation.cardTopicID == "expression")

    #expect(navigation.selectSource(at: 7, annotation: nil, in: lessons) == nil)
    #expect(navigation.selectedTopicIDs.isEmpty)
    #expect(navigation.selectedSpans.isEmpty)
    #expect(navigation.cardTopicID == "expression")
}

@Test func lessonPagingPreservesSourceHighlightAndTracksTopicID() {
    let span = SourceSpan(location: 0, length: 3, startLine: 1, endLine: 1)
    let initial = [
        Lesson(topicID: "first", depth: .full, spans: [span]),
        Lesson(topicID: "second", depth: .full),
    ]
    let appended = initial + [Lesson(topicID: "third", depth: .full)]
    var navigation = TeachingNavigation()
    #expect(navigation.cardIndex(in: []) == nil)
    #expect(navigation.moveCard(by: 1, in: []) == false)

    navigation.locate("first", in: initial)
    #expect(navigation.moveCard(by: 1, in: initial) == true)
    #expect(navigation.cardTopicID == "second")
    #expect(navigation.cardIndex(in: appended) == 1)

    navigation.showCard("third")
    #expect(navigation.cardIndex(in: appended) == 2)
    #expect(navigation.moveCard(by: 1, in: appended) == true)
    #expect(navigation.cardTopicID == "third")
    #expect(navigation.cardIndex(in: initial) == 0)
    #expect(navigation.selectedTopicIDs == ["first"])
    #expect(navigation.highlightedRanges(annotation: nil) == [span.nsRange])
}

@Test func sourceNavigationUsesAnnotatedDisplayCoordinates() throws {
    let source = "name = '猫🙂'\nprint(name)"
    let call = try #require(SourceSpan.resolve(.init(quote: "print(name)"), in: source))
    let lesson = Lesson(topicID: "call", depth: .full, spans: [call], body: "调用 print。")
    let annotation = AnnotationComposer.compose(
        source: source, language: .python, mode: .syntaxOnly,
        result: TeachingResult(lessons: [lesson], status: .structured)
    )
    let annotated = annotation.text as NSString
    let displayCall = annotated.range(of: "print(name)")
    let displayComment = annotated.range(of: "调用 print。")
    try #require(displayComment.location != NSNotFound)
    var navigation = TeachingNavigation()

    #expect(navigation.selectSource(at: displayCall.location, annotation: annotation, in: [lesson]) == "call")
    #expect(navigation.highlightedRanges(annotation: annotation) == [displayCall])
    #expect(navigation.selectSource(at: displayComment.location, annotation: annotation, in: [lesson]) == nil)
    #expect(navigation.selectedTopicIDs == ["call"])
    #expect(navigation.highlightedRanges(annotation: annotation) == [displayCall])
}

@Test func familiarityAdvanceEntersCompletionCardAndStepsBack() {
    let lessons = [
        Lesson(topicID: "first", depth: .full),
        Lesson(topicID: "second", depth: .full),
    ]
    var navigation = TeachingNavigation()

    navigation.advanceAfterFamiliarity(from: "first", in: lessons)
    #expect(!navigation.showsCompletionCard)
    #expect(navigation.cardTopicID == "second")

    navigation.advanceAfterFamiliarity(from: "second", in: lessons)
    #expect(navigation.showsCompletionCard)
    #expect(navigation.moveCard(by: 1, in: lessons) == true)
    #expect(navigation.showsCompletionCard)

    #expect(navigation.moveCard(by: -1, in: lessons) == true)
    #expect(!navigation.showsCompletionCard)
    #expect(navigation.cardTopicID == "second")

    navigation.advanceAfterFamiliarity(from: "second", in: lessons)
    #expect(navigation.showsCompletionCard)
    navigation.showCard("first")
    #expect(!navigation.showsCompletionCard)
    #expect(navigation.cardTopicID == "first")
}
