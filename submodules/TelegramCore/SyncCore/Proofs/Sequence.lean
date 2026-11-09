import SyncCore.Sequence

/-! What `SyncCore.classify` decides: the span rule of `SequenceSpan.classify`
(`Sources/State/Sync/SyncSequencing.swift`), stated as equivalences. -/

namespace Proofs

open SyncCore

theorem classify_alreadyApplied_iff (l : Nat) (h : Bool) (s : Span) :
    classify l h s = .alreadyApplied ↔ s.last ≤ l := by
  unfold classify
  by_cases h1 : s.last ≤ l <;> simp [h1] <;> split <;> simp

theorem classify_apply_iff (l : Nat) (h : Bool) (s : Span) :
    classify l h s = .apply ↔ (l < s.last ∧ h = false ∧ l + s.count = s.last) := by
  unfold classify
  by_cases h1 : s.last ≤ l
  · simp [h1]; omega
  · cases h <;> by_cases h2 : l + s.count = s.last <;> simp [h1, h2] <;> omega

theorem classify_apply_advances (l : Nat) (h : Bool) (s : Span) :
    classify l h s = .apply → l < s.last := by
  intro e
  exact ((classify_apply_iff l h s).mp e).1

end Proofs
