mod common;

#[test]
fn sync_generic_instances_use_boxed_red_arg_entries() {
    let actual = common::run(
        "ClassFBoundaryD",
        &[
            "sync:State:3",
            "sync:Input:3",
            "sync:Effect:3",
            "sync:Stepped:3",
        ],
    );
    assert_eq!(
        actual,
        [
            "3:true,false",
            "true,false | SyncCore.Sync.Input.account (SyncCore.Account.Input.prebuiltAdded 3) | (SyncCore.Sync.Input.priority (SyncCore.Priority.Input.idle))",
            "true,false | SyncCore.Sync.Effect.account (SyncCore.Account.Effect.replayPrebuilt { n := 3 } 4) | SyncCore.Sync.Effect.channels (SyncCore.Channels.Effect.resetsSettled)",
            "true,false",
        ]
    );
}

#[test]
fn one_boundary_generic_instances_use_boxed_red_arg_and_default_entries() {
    let actual = common::run(
        "ClassFBoundaryD",
        &[
            "one:HostPlan:3",
            "one:HostEffect:3",
            "one:Position:3",
            "one:HostInput:3",
            "one:Input:3",
            "one:MachineEffect:3",
            "one:Reoffer:3",
            "one:Effect:3",
            "one:Posted:3",
            "one:Head:3",
            "one:Kept:3",
            "one:Glue:3",
            "one:State:3",
            "one:SteppedDefault:3",
        ],
    );
    assert_eq!(
        actual,
        [
            "true,false",
            "true,false",
            "true,false",
            "true,false | SyncCore.One.HostInput.firstPageChainEnd 3 | SyncCore.One.HostInput.launched",
            "true,false | SyncCore.One.Input.post (SyncCore.Sync.Input.account (SyncCore.Account.Input.launched)) 3 | SyncCore.One.Input.run",
            "true,false",
            "true,false | SyncCore.One.Reoffer.readState { peer := 3, thread := none } | (SyncCore.One.Reoffer.refs { peer := 3, kind := SyncCore.Refs.Kind.story })",
            "true,false",
            "true,false",
            "true,false | SyncCore.One.Head.posted 3 | SyncCore.One.Head.launched",
            "true,false",
            "true,false",
            "true,false",
            "3:0,0,0",
        ]
    );
}

#[test]
fn one_boundary_page_repr_and_machine_effect_shared_inputs_preserve_values() {
    let actual = common::run(
        "ClassFBoundaryD",
        &[
            "one:PageRepr:3",
            "one:MachineEffectShared:0:3",
            "one:MachineEffectShared:1:3",
            "one:MachineEffectShared:2:3",
            "one:MachineEffectShared:3:3",
            "one:MachineEffectShared:4:3",
            "one:MachineEffectShared:5:3",
            "one:MachineEffectShared:6:3",
            "one:MachineEffectShared:7:3",
            "one:MachineEffectShared:8:3",
            "one:MachineEffectShared:9:3",
            "one:MachineEffectShared:10:3",
        ],
    );
    assert_eq!(
        actual,
        [
            "{ channel := some { id := 3 }, rank := [4, 5, 6] } || { known := true, store := [{ channel := some { id := 3 }, rank := [4, 5, 6] }, { channel := some { id := 4 }, rank := [7, 8, 9] }, { channel := none, rank := [10, 11, 12] }], named := [{ id := 3 }, { id := 4 }, { id := 5 }], tops := [{ channel := { id := 3 }, rank := [4, 5, 6], stored := false }, { channel := { id := 4 }, rank := [7, 8, 9], stored := true }, { channel := { id := 5 }, rank := [10, 11, 12], stored := false }], channels := [{ id := 6 }, { id := 7 }, { id := 8 }], lastPending := [{ id := 9 }, { id := 10 }, { id := 11 }], inChain := true, generation := 3, holeAbove := false }",
            "0/0 # unchanged",
            "1/1 # unchanged",
            "2/2 # unchanged",
            "3/3 # unchanged",
            "4/4 # unchanged",
            "5/5 # unchanged",
            "6/6 # unchanged",
            "7/7 # unchanged",
            "8/8 # unchanged",
            "9/9 # unchanged",
            "10/10 # unchanged",
        ]
    );
}
