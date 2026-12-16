"""Generate the Agda binding's record order and constructor numbers from the CDDL layouts."""
from conway import TYPES

BINDINGS = """
C.Credential spec-credential
C.BaseAddr base-address
C.BootstrapAddr bootstrap-address
C.RewardAddress reward-address
C.HSVKey spec-key
C.Tag redeemer-purpose
C.HSLanguage language
C.Timelock spec-timelock
C.HSTimelock timelock-script
C.HSPlutusScript plutus-script
C.LanguageCostModels cost-models
C.DrepThresholds drep-thresholds
C.PoolThresholds pool-thresholds
C.Acnt account
C.PParams protocol-parameters
C.PParamsUpdate protocol-update
C.StakePoolParams pool-parameters
C.PState pool-state
C.DelegEnv deleg-env
C.CertEnv cert-env
C.DCert spec-certificate
C.DepositPurpose deposit-purpose
C.GovRole role
C.Anchor spec-anchor
C.VDeleg vote-delegation
C.Vote vote
C.GovVote gov-vote
C.GovVotes gov-votes
C.GovProposal gov-proposal
C.GovActionState gov-action-state
C.GovAction gov-action
C.EnactState enact-state
C.EnactEnv enact-env
C.StakeDistrs stake-distributions
C.RatifyEnv ratify-env
C.RatifyState ratify-state
C.TxBody spec-body
C.TxWitnesses spec-witnesses
C.Tx spec-transaction
C.UTxOEnv utxo-env
C.LEnv ledger-env
C.HsRewardUpdate reward-update
C.Snapshot snapshot
C.Snapshots snapshots
B.BHBody spec-header-body
B.BHeader spec-header
B.HSBlock spec-block
O.SpecDState deleg-state
O.SpecGState governance-cert-state
O.SpecCertState cert-state
O.SpecGovEnv gov-env
O.SpecLState ledger-state
O.SpecPoolReapState pool-reap-state
O.SpecEpochState epoch-state
O.SpecNewEpochState new-epoch-state
O.SpecChainState chain-state
"""


def instance(binding, name):
    module = binding.split(".")[0]
    layout = TYPES[name]
    print(f"instance ToTerm {binding} where")
    if isinstance(layout, dict):
        fields = [f"term mode ({module}.{key} x)" for key in layout]
        print("  term mode x = TList [" + ",\n                       ".join(fields) + "]")
    elif layout[0] == "enum":
        for i, tag in enumerate(layout[1]):
            print(f"  term _ {module}.{tag} = TInt {i}")
    else:
        if layout[0] != "variant":
            raise ValueError(name)
        for i, (tag, fields) in enumerate(layout[1].items()):
            args = [f"x{n}" for n in range(len(fields))]
            pattern = " ".join([f"{module}.{tag}", *args])
            values = [f"TInt {i}", *(f"term mode {x}" for x in args)]
            print(f"  term {'mode' if args else '_'} ({pattern}) = TList [{', '.join(values)}]")


if __name__ == "__main__":
    for line in BINDINGS.strip().splitlines():
        instance(*line.split())
