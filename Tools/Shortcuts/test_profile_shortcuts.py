"""Check the input path in the maintained Shortcuts before signing."""
import plistlib
import unittest

from build_profile_shortcuts import PROFILES, ROOT, build


def attachment(token):
    return token["Value"]["attachmentsByRange"]["{0, 1}"]


class ProfileShortcutTests(unittest.TestCase):
    def test_model_receives_shortcut_input(self):
        for profile in PROFILES:
            with self.subTest(name=profile["name"]):
                xml = ROOT / (profile["name"] + ".xml")
                workflow = plistlib.loads(xml.read_bytes())
                self.assertEqual(workflow, build(profile))
                actions = workflow["WFWorkflowActions"]
                model, = [action["WFWorkflowActionParameters"] for action in actions
                          if action["WFWorkflowActionIdentifier"] == "is.workflow.actions.askllm"]
                source = attachment(model["WFLLMPrompt"])
                self.assertEqual(source["Type"], "ActionOutput")
                reader, = [action for action in actions
                           if action["WFWorkflowActionParameters"].get("UUID") == source["OutputUUID"]]
                self.assertEqual(reader["WFWorkflowActionIdentifier"], "is.workflow.actions.gettext")
                text = reader["WFWorkflowActionParameters"]["WFTextActionText"]
                self.assertEqual(attachment(text), {"Type": "ExtensionInput"})
                self.assertFalse(model["WFAllowWebSearch"])
                self.assertFalse(model["FollowUp"])


if __name__ == "__main__":
    unittest.main()
