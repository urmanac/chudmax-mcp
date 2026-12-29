# hermes-test

A second Hermes for tests. It shares nothing with the real one except the chart, the image mirror and the engine.

**The engine has one slot.** While this instance works, the real Hermes and the chat page wait. Run long jobs at night, with a
hard stop.

## Before the first start

The Secret is made by hand. This asks for the engine key without showing it, and makes up the other key:

    kubectl create namespace hermes-test --dry-run=client -o yaml | kubectl apply -f -
    printf 'Engine key: '; read -rs K; echo
    printf 'API_SERVER_KEY=%s\nENGINE_API_KEY=%s\n' "$(openssl rand -hex 32)" "$K" |
      kubectl -n hermes-test create secret generic hermes-test --from-env-file=/dev/stdin
    unset K

Without it the pod does not start and the layer `apps-test` stays not Ready. Nothing else is affected.

## Use

    kubectl -n hermes-test exec -it deploy/hermes-test -- hermes chat

## Check the fence

The first must answer, the other two must time out:

    kubectl -n hermes-test exec deploy/hermes-test -- curl -sm 5 http://chudmax-engine-chudmax-engine.chudmax-releases:8080/health
    kubectl -n hermes-test exec deploy/hermes-test -- curl -sm 5 http://chudmax-mcp-chudmax-mcp.chudmax-releases:8080/mcp
    kubectl -n hermes-test exec deploy/hermes-test -- curl -sm 5 http://mecris-house.chudmax-releases:8765/

## Start over

The volume is not deleted with the release. To empty it:

    kubectl -n hermes-test scale deploy/hermes-test --replicas=0
    kubectl -n hermes-test delete pvc hermes-test
    flux -n hermes-test reconcile helmrelease hermes-test --force
