import XCTest
@testable import SwiftBot

final class AutomationTemplateCatalogTests: XCTestCase {
    func testBanTemplatesStartDisabledAndPreserveHistory() {
        let templates = AutomationTemplate.moderationCatalog.filter { template in
            template.rule.steps.contains { $0.memberOp == .ban }
        }
        XCTAssertFalse(templates.isEmpty)
        for template in templates {
            XCTAssertFalse(template.rule.enabled)
            XCTAssertFalse(template.rule.filters.isEmpty)
            XCTAssertTrue(template.rule.steps.filter { $0.memberOp == .ban }.allSatisfy { ($0.banDeleteMessageSeconds ?? 0) == 0 })
        }
    }

    func testBanStepRoundTripsAndRejectsInvalidCleanup() throws {
        let step = Automations.Step(kind: .modifyMember, memberOp: .ban, kickReason: "Spam", banDeleteMessageSeconds: 3600)
        XCTAssertEqual(try JSONDecoder().decode(Automations.Step.self, from: JSONEncoder().encode(step)), step)
        for value in [-1, 604801] {
            XCTAssertThrowsError(try Automations.Step(kind: .modifyMember, memberOp: .ban, banDeleteMessageSeconds: value).validate())
        }
        let legacy = Automations.Step(kind: .modifyMember, memberOp: .kick, kickReason: "Spam")
        XCTAssertEqual(try JSONDecoder().decode(Automations.Step.self, from: JSONEncoder().encode(legacy)), legacy)
    }

    func testEveryTemplateValidates() throws {
        for template in AutomationTemplate.catalog {
            var rule = template.rule
            XCTAssertFalse(rule.steps.isEmpty, "Template \(template.id) has no steps")
            if template.id == "mod-keyword-alert" {
                // Simulate choosing the server's moderator channel in the editor.
                let index = try XCTUnwrap(rule.steps.firstIndex { $0.kind == .sendMessage })
                rule.steps[index].channelId = "123456789012345678"
            }
            XCTAssertNoThrow(try rule.validate(), "Template \(template.id) does not validate")
        }
    }

    func testModeratorAlertRequiresExplicitDestination() throws {
        let template = try XCTUnwrap(AutomationTemplate.moderationCatalog.first { $0.id == "mod-keyword-alert" })
        var rule = template.rule
        XCTAssertFalse(rule.enabled)
        let index = try XCTUnwrap(rule.steps.firstIndex { $0.kind == .sendMessage })
        XCTAssertEqual(rule.steps[index].sendTarget, .specificChannel)
        XCTAssertNil(rule.steps[index].channelId)

        for enabled in [false, true] {
            rule.enabled = enabled
            for channelID in [nil, "", "  "] as [String?] {
                rule.steps[index].channelId = channelID
                XCTAssertThrowsError(try rule.validate()) { error in
                    guard case ValidationError.invalidValue("Choose a destination channel") = error else {
                        return XCTFail("Unexpected validation error: \(error)")
                    }
                }
            }
            rule.steps[index].channelId = "123456789012345678"
            XCTAssertNoThrow(try rule.validate())
        }
    }

    func testTemplateIDsAreUnique() {
        let ids = AutomationTemplate.catalog.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count, "Duplicate template IDs: \(ids)")
    }

    func testTemplatesSitInTheirCatalogsCategory() {
        for category in Automations.Category.allCases {
            for template in AutomationTemplate.catalog(for: category) {
                XCTAssertEqual(template.rule.category, category, "Template \(template.id) is in the wrong catalog")
                XCTAssertTrue(
                    Automations.TriggerKind.visibleCases(for: category).contains(template.rule.trigger.kind),
                    "Template \(template.id) uses a trigger the \(category) editor can't show"
                )
            }
        }
    }

    // An empty inChannel filter matches every channel, so a template that
    // relies on the user picking channels must not start enabled.
    func testTemplatesNeedingAChannelStartDisabled() {
        for template in AutomationTemplate.catalog {
            let needsChannel = template.rule.filters.contains { $0.kind == .inChannel && ($0.channelIds ?? []).isEmpty }
            if needsChannel {
                XCTAssertFalse(template.rule.enabled, "Template \(template.id) would act on every channel until configured")
            }
        }
    }
}
