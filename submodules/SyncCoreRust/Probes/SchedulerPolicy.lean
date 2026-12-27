import SyncCore.Sched.Policy

open SyncCore.Sched

private def classOf : String → Option Class
  | "catchUp" => some .catchUp
  | "visible" => some .visible
  | "edit" => some .edit
  | "refs" => some .refs
  | "background" => some .background
  | "pull" => some .pull
  | "default" => some default
  | _ => none

private def orderOf : String → Option Order
  | "newestFirst" => some .newestFirst
  | "oldestFirst" => some .oldestFirst
  | "ranked" => some .ranked
  | "table" => some .table
  | "default" => some default
  | _ => none

private def requeueOf : String → Option Requeue
  | "keep" => some .keep
  | "front" => some .front
  | "back" => some .back
  | "backIfShown" => some .backIfShown
  | "default" => some default
  | _ => none

private def definiteOf (text : String) : Option OnDefinite :=
  match text.splitOn "/" with
  | ["reject"] => some .reject
  | ["pause", duration] => duration.toNat?.map OnDefinite.pause
  | ["retry"] => some .retry
  | ["rejectAndEnd"] => some .rejectAndEnd
  | ["default"] => some default
  | _ => none

private def cancelOf (text : String) : Option CancelRule :=
  match text.splitOn "/" with
  | ["never"] => some .never
  | ["onUnwant", grace] => grace.toNat?.map CancelRule.onUnwant
  | ["onSupersede"] => some .onSupersede
  | ["preemptBelow"] => some .preemptBelow
  | ["default"] => some default
  | _ => none

private def ladderOf (text : String) : Option Ladder := do
  match text.splitOn "/" with
  | ["default"] => return default
  | [steps, settle] =>
    let steps ← if steps == "-" then some [] else (steps.splitOn ",").mapM String.toNat?
    return ⟨steps, ← settle.toNat?⟩
  | _ => none

private def basicPolicy : Policy :=
  { cls := .catchUp, group := 7, limit := 3, perKey := true, order := .oldestFirst,
    requeue := .back, onDefinite := .pause 110, cancel := .onUnwant 1000, delay := 20,
    settle := none, lease := none, reask := none, period := none }

private def timedPolicy : Policy :=
  { basicPolicy with
    settle := some (45, 90), lease := some 200, reask := some ⟨[25, 50, 100], 500⟩,
    period := some 300, idleOnly := true, cooldown := some 700 }

private def policyOf : String → Option Policy
  | "default" => some default
  | "basic" => some basicPolicy
  | "explicitDefaults" => some { basicPolicy with idleOnly := false, cooldown := none }
  | "timed" => some timedPolicy
  | "class" => some { timedPolicy with cls := .pull }
  | "group" => some { timedPolicy with group := 8 }
  | "limit" => some { timedPolicy with limit := 0 }
  | "perKey" => some { timedPolicy with perKey := false }
  | "order" => some { timedPolicy with order := .table }
  | "requeue" => some { timedPolicy with requeue := .front }
  | "definite" => some { timedPolicy with onDefinite := .pause 111 }
  | "cancel" => some { timedPolicy with cancel := .onUnwant 999 }
  | "delay" => some { timedPolicy with delay := 0 }
  | "settleQuiet" => some { timedPolicy with settle := some (46, 90) }
  | "settleCap" => some { timedPolicy with settle := some (45, 91) }
  | "settleNone" => some { timedPolicy with settle := none }
  | "settleZero" => some { basicPolicy with settle := some (0, 0) }
  | "lease" => some { timedPolicy with lease := some 201 }
  | "leaseNone" => some { timedPolicy with lease := none }
  | "leaseZero" => some { basicPolicy with lease := some 0 }
  | "ladderOrder" => some { timedPolicy with reask := some ⟨[50, 25, 100], 500⟩ }
  | "ladderSettle" => some { timedPolicy with reask := some ⟨[25, 50, 100], 501⟩ }
  | "ladderNone" => some { timedPolicy with reask := none }
  | "ladderEmpty" => some { basicPolicy with reask := some ⟨[], 0⟩ }
  | "period" => some { timedPolicy with period := some 301 }
  | "periodNone" => some { timedPolicy with period := none }
  | "periodZero" => some { basicPolicy with period := some 0 }
  | "idleOnly" => some { timedPolicy with idleOnly := false }
  | "cooldown" => some { timedPolicy with cooldown := some 701 }
  | "cooldownNone" => some { timedPolicy with cooldown := none }
  | "cooldownZero" => some { basicPolicy with cooldown := some 0 }
  | _ => none

@[noinline, nospecialize]
private def eqText [DecidableEq α] (parse : String → Option α) (left right : String) : Option String := do
  return toString (decide ((← parse left) = (← parse right)))

@[noinline, nospecialize]
private def reprText [Repr α] (parse : String → Option α) (input : String) : Option String := do
  return String.ofList ((reprStr (← parse input)).toList.filter (!·.isWhitespace))

private def observe (value : String) : Option String := do
  match value.splitOn ":" with
  | ["class", left, right] => eqText classOf left right
  | ["order", left, right] => eqText orderOf left right
  | ["requeue", left, right] => eqText requeueOf left right
  | ["definite", left, right] => eqText definiteOf left right
  | ["cancel", left, right] => eqText cancelOf left right
  | ["ladder", left, right] => eqText ladderOf left right
  | ["policy", left, right] => eqText policyOf left right
  | ["class", input] => reprText classOf input
  | ["order", input] => reprText orderOf input
  | ["requeue", input] => reprText requeueOf input
  | ["definite", input] => reprText definiteOf input
  | ["cancel", input] => reprText cancelOf input
  | ["ladder", input] => reprText ladderOf input
  | ["policy", input] => reprText policyOf input
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
