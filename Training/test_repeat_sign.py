"""Training-only checks. Run with the Python environment from repeat_sign.py."""

import unittest
from unittest.mock import Mock, patch

import evaluate_repeat
import numpy as np
import repeat_sign as training
import torch
from repeat_sign import Sign


class TrainingTests(unittest.TestCase):
    def test_close_neighbors_are_training_examples_for_all_five_labels(self):
        base, labels = training.drawn(96, 916, style="compact")
        with patch.object(training, "close_neighbor", wraps=training.close_neighbor) as neighbor:
            busy, busy_labels = training.drawn(96, 916, style="crowded")
            self.assertEqual(neighbor.call_count, len(busy_labels))
        self.assertTrue(torch.equal(labels, busy_labels))
        self.assertEqual(set(busy_labels.tolist()), set(Sign))
        self.assertEqual(base.shape, busy.shape)
        self.assertFalse(torch.equal(base, busy))
        self.assertTrue(torch.isfinite(busy).all() and busy.min() >= 0 and busy.max() <= 1)

    def test_hard_cases_get_extra_weight_without_dropping_easy_examples(self):
        # Exactly one hard example in a batch of eight.
        logits = torch.zeros(8, 5)
        logits[:, Sign.START] = 2
        logits[0, Sign.END] = 4
        labels = torch.full((8,), int(Sign.START))
        logits.requires_grad_()
        base = torch.nn.functional.cross_entropy(logits, labels, label_smoothing=0.05)
        reference = torch.autograd.grad(base, logits)[0]
        actual = torch.autograd.grad(training.training_loss(logits, labels), logits)[0]
        self.assertGreater(float(actual[0].norm()), float(reference[0].norm()))
        self.assertTrue(torch.allclose(actual[1:], reference[1:]))

    def test_plain_bar_mistaken_for_end_costs_more_than_reverse(self):
        logits = torch.zeros(8, 5)
        logits[:, Sign.END] = 3
        plain = torch.full((8,), int(Sign.PLAIN))
        end = torch.full((8,), int(Sign.END))
        other = logits[:, [Sign.OTHER, Sign.END, Sign.START, Sign.PLAIN, Sign.BOTH]]
        self.assertGreater(training.training_loss(logits, plain), training.training_loss(other, end))

    def test_review_only_uncertain_inputs_and_restore_the_direction(self):
        patches = np.zeros((2, 1, 48, 48), dtype=np.float32)
        patches[1, 0, 0, 0] = 1
        patches[1, 0, 1, 2] = 0.5
        scores = np.array([[0, 0.85, 0.15, 0, 0], [0, 0.2, 0, 0.8, 0]], dtype=np.float32)
        model = Mock()
        model.predict.side_effect = [{"scores": [[0, 0.2, 0.8, 0, 0]]}] + [{"scores": [[0, 0.6, 0, 0.4, 0]]}] * 4
        reviewed, agrees = evaluate_repeat.reviewed_scores(model, patches, scores)
        self.assertEqual(model.predict.call_count, 5)
        views = [call.args[0]["patch"] for call in model.predict.call_args_list]
        self.assertEqual([np.flatnonzero(v == 0.5).item() for v in views], [93, 49, 51, 2, 98])
        self.assertEqual([int(np.sum(v == 1)) for v in views], [1, 0, 1, 0, 1])
        np.testing.assert_array_equal(reviewed[0], scores[0])
        self.assertAlmostEqual(float(reviewed[1, Sign.END]), 3.2 / 6, places=6)
        np.testing.assert_array_equal(agrees, [True, False])


if __name__ == "__main__":
    unittest.main()
