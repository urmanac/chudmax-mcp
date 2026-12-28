# Third-party notices

`chudmax-mcp` itself is licensed under the Apache License 2.0 (see [LICENSE](LICENSE) and
[NOTICE](NOTICE)). This file lists the third-party material that this repository contains
or that its published artifacts redistribute, with each work's license and copyright
notice. It is a statement of fact about what is included, not legal advice.

## 1. Material contained in this repository's source

These files are adapted from `github.com/fluxcd/flux2-monitoring-example` (paths in the "From" column are
relative to that repository). Each file's header comment names its upstream file.

| Path | From | License | Copyright |
|---|---|---|---|
| `k8s/monitoring/configs/podmonitor-flux.yaml` | `monitoring/configs/podmonitor.yaml`; modified (explicit namespace, the part-of label value, one controller name added, header comment) | Apache-2.0 | The Flux authors (the upstream file has no copyright header) |
| `k8s/monitoring/controllers/namespace.yaml` | `monitoring/controllers/kube-prometheus-stack/namespace.yaml`; modified (one label added, one removed, header comment) | Apache-2.0 | The Flux authors (the upstream file has no copyright header) |
| `k8s/monitoring/controllers/kube-prometheus-stack/kustomization.yaml` | `monitoring/controllers/kube-prometheus-stack/kustomization.yaml`; modified (one resource dropped, the part-of label value, header comment) | Apache-2.0 | The Flux authors (the upstream file has no copyright header) |
| `k8s/monitoring/controllers/kube-prometheus-stack/release.yaml` | `monitoring/controllers/kube-prometheus-stack/release.yaml`; modified (labels, Prometheus selector and discovery values, Grafana disabled and the inline admin password removed, header comment) | Apache-2.0 | The Flux authors (the upstream file has no copyright header) |
| `k8s/monitoring/controllers/kube-prometheus-stack/repository.yaml` | `monitoring/controllers/kube-prometheus-stack/repository.yaml`; modified (two labels added, header comment) | Apache-2.0 | The Flux authors (the upstream file has no copyright header) |
| `k8s/monitoring/controllers/kube-prometheus-stack/kube-state-metrics-config.yaml` | `monitoring/controllers/kube-prometheus-stack/kube-state-metrics-config.yaml`; modified (three resource kinds added, as the file's header states) | Apache-2.0 | The Flux authors (the upstream file has no copyright header) |
| `k8s/monitoring/controllers/kube-prometheus-stack/kustomizeconfig.yaml` | `monitoring/controllers/kube-prometheus-stack/kustomizeconfig.yaml`; same content, re-indented, with a header comment added | Apache-2.0 | The Flux authors (the upstream file has no copyright header) |

The upstream repository ships a `LICENSE` (Apache-2.0) and no `NOTICE` file. The
comparison was made against the upstream `main` branch when this file was written. The
other files under `k8s/monitoring/` (the remaining monitors, rules, metric templates,
network policy, dashboards and kustomizations) have no counterpart file in the upstream
example; the directory follows that example's two-profile layout.

No source is vendored: there is no `vendor/` directory, and the Python ticket server
(`k8s/tickets-mcp/tools/mcp/ticket_mcp.py`) imports only the Python standard library.

## 2. Go modules linked into the published fetcher image

The fetcher binary in `ghcr.io/urmanac/chudmax/fetcher` is statically linked, so the image
redistributes the modules below in binary form, together with the Go standard library and
runtime (BSD-3-Clause, Copyright 2009 The Go Authors). The image carries each module's own
license, notice, patent and author files under `/usr/share/licenses/fetcher/<module path>/`
(Go's own under `/usr/share/licenses/fetcher/go/`); `k8s/image/Dockerfile` collects them at
build time from exactly the packages linked for the target platform. Where a module keeps
a separate license beside third-party code below its root, that file is carried under the
same relative path (for example
`/usr/share/licenses/fetcher/k8s.io/apimachinery/third_party/forked/golang/LICENSE`). The
project's own `LICENSE` and `NOTICE` are in both published images under
`/usr/share/licenses/chudmax-mcp/`.

The table is the linked set for `linux/amd64` at the versions in `k8s/fetcher/go.mod` when
this file was written. `go.mod` and the files inside the image are authoritative; the
table goes stale when dependencies are bumped.

| Module | Version | License (SPDX) | Copyright notice in its license file |
|---|---|---|---|
| `github.com/cyphar/filepath-securejoin` | v0.7.0 | BSD-3-Clause AND MPL-2.0 | Copyright (C) 2014-2015 Docker Inc & Go Authors; Copyright (C) 2017-2024 SUSE LLC |
| `github.com/davecgh/go-spew` | v1.1.2-0.20180830191138-d8f796af33cc | ISC | Copyright (c) 2012-2016 Dave Collins |
| `github.com/emicklei/go-restful/v3` | v3.13.0 | MIT | Copyright (c) 2012,2013 Ernest Micklei |
| `github.com/evanphx/json-patch/v5` | v5.9.11 | BSD-3-Clause | Copyright (c) 2014, Evan Phoenix |
| `github.com/fluxcd/pkg/apis/acl` | v0.12.0 | Apache-2.0 | see the module LICENSE |
| `github.com/fluxcd/pkg/apis/meta` | v1.38.0 | Apache-2.0 | see the module LICENSE |
| `github.com/fluxcd/pkg/http/fetch` | v0.32.0 | Apache-2.0 | see the module LICENSE |
| `github.com/fluxcd/pkg/tar` | v1.4.0 | BSD-3-Clause | Copyright (c) 2017 The Go Authors |
| `github.com/fluxcd/source-controller/api` | v1.10.2 | Apache-2.0 | see the module LICENSE |
| `github.com/fxamacker/cbor/v2` | v2.9.2 | MIT | Copyright (c) 2019-present Faye Amacker |
| `github.com/go-jose/go-jose/v4` | v4.1.9 | Apache-2.0 AND BSD-3-Clause | see the module LICENSE; `json/LICENSE`: Copyright (c) 2012 The Go Authors |
| `github.com/go-logr/logr` | v1.4.4 | Apache-2.0 | see the module LICENSE |
| `github.com/go-openapi/jsonpointer` | v1.0.0 | Apache-2.0 | see the module LICENSE |
| `github.com/go-openapi/jsonreference` | v1.0.0 | Apache-2.0 | see the module LICENSE |
| `github.com/go-openapi/swag` | v0.27.1 | Apache-2.0 | see the module LICENSE |
| `github.com/go-openapi/swag/cmdutils` | v0.27.1 | Apache-2.0 | see the module LICENSE |
| `github.com/go-openapi/swag/conv` | v0.27.1 | Apache-2.0 | see the module LICENSE |
| `github.com/go-openapi/swag/fileutils` | v0.27.1 | Apache-2.0 | see the module LICENSE |
| `github.com/go-openapi/swag/jsonutils` | v0.27.1 | Apache-2.0 | see the module LICENSE |
| `github.com/go-openapi/swag/loading` | v0.27.1 | Apache-2.0 | see the module LICENSE |
| `github.com/go-openapi/swag/mangling` | v0.27.1 | Apache-2.0 | see the module LICENSE |
| `github.com/go-openapi/swag/netutils` | v0.27.1 | Apache-2.0 | see the module LICENSE |
| `github.com/go-openapi/swag/pools` | v0.27.1 | Apache-2.0 | see the module LICENSE |
| `github.com/go-openapi/swag/stringutils` | v0.27.1 | Apache-2.0 | see the module LICENSE |
| `github.com/go-openapi/swag/typeutils` | v0.27.1 | Apache-2.0 | see the module LICENSE |
| `github.com/go-openapi/swag/yamlutils` | v0.27.1 | Apache-2.0 | see the module LICENSE |
| `github.com/google/gnostic-models` | v0.7.0 | Apache-2.0 | see the module LICENSE |
| `github.com/google/uuid` | v1.6.0 | BSD-3-Clause | Copyright (c) 2009,2014 Google Inc. |
| `github.com/hashicorp/go-cleanhttp` | v0.5.2 | MPL-2.0 | see the module LICENSE |
| `github.com/hashicorp/go-retryablehttp` | v0.7.8 | MPL-2.0 | Copyright (c) 2015 HashiCorp, Inc. |
| `github.com/json-iterator/go` | v1.1.12 | MIT | Copyright (c) 2016 json-iterator |
| `github.com/klauspost/cpuid/v2` | v2.2.10 | MIT | Copyright (c) 2015 Klaus Post |
| `github.com/modern-go/concurrent` | v0.0.0-20180306012644-bacd9c7ef1dd | Apache-2.0 | see the module LICENSE |
| `github.com/modern-go/reflect2` | v1.0.3-0.20250322232337-35a7c28c31ee | Apache-2.0 | see the module LICENSE |
| `github.com/munnerz/goautoneg` | v0.0.0-20191010083416-a7dc8b61c822 | BSD-3-Clause | Copyright (c) 2011, Open Knowledge Foundation Ltd. |
| `github.com/opencontainers/go-digest` | v1.0.1-0.20220411205349-bde1400a84be | Apache-2.0 | Copyright 2019, 2020 OCI Contributors; Copyright 2016 Docker, Inc. |
| `github.com/opencontainers/go-digest/blake3` | v0.0.0-20261015205711-63db54280247 | Apache-2.0 | see the module LICENSE |
| `github.com/spf13/pflag` | v1.0.10 | BSD-3-Clause | Copyright (c) 2012 Alex Ogier.; Copyright (c) 2012 The Go Authors |
| `github.com/spiffe/go-spiffe/v2` | v2.10.0 | Apache-2.0 | see the module LICENSE |
| `github.com/x448/float16` | v0.8.4 | MIT | Copyright (c) 2019 Montgomery Edwards⁴⁴⁸ and Faye Amacker |
| `github.com/zeebo/blake3` | v0.2.4 | CC0-1.0 | see the module LICENSE |
| `go.yaml.in/yaml/v2` | v2.4.4 | Apache-2.0 AND MIT | Copyright 2011-2016 Canonical Ltd.; Copyright (c) 2006 Kirill Simonov |
| `go.yaml.in/yaml/v3` | v3.0.5 | Apache-2.0 AND MIT | Copyright (c) 2006-2010 Kirill Simonov; Copyright (c) 2006-2011 Kirill Simonov; Copyright (c) 2011-2019 Canonical Ltd |
| `golang.org/x/net` | v0.61.0 | BSD-3-Clause | Copyright 2009 The Go Authors |
| `golang.org/x/oauth2` | v0.36.0 | BSD-3-Clause | Copyright 2009 The Go Authors |
| `golang.org/x/sys` | v0.49.0 | BSD-3-Clause | Copyright 2009 The Go Authors |
| `golang.org/x/term` | v0.47.0 | BSD-3-Clause | Copyright 2009 The Go Authors |
| `golang.org/x/text` | v0.43.0 | BSD-3-Clause | Copyright 2009 The Go Authors |
| `golang.org/x/time` | v0.15.0 | BSD-3-Clause | Copyright 2009 The Go Authors |
| `google.golang.org/genproto/googleapis/rpc` | v0.0.0-20260817212433-ac3dfec99bb1 | Apache-2.0 | see the module LICENSE |
| `google.golang.org/grpc` | v1.85.0 | Apache-2.0 | see the module LICENSE |
| `google.golang.org/protobuf` | v1.36.12 | BSD-3-Clause | Copyright (c) 2018 The Go Authors |
| `gopkg.in/inf.v0` | v0.9.1 | BSD-3-Clause | Copyright (c) 2012 Péter Surányi. Portions Copyright (c) 2009 The Go |
| `k8s.io/api` | v0.37.1 | Apache-2.0 | see the module LICENSE |
| `k8s.io/apiextensions-apiserver` | v0.37.1 | Apache-2.0 | see the module LICENSE |
| `k8s.io/apimachinery` | v0.37.1 | Apache-2.0 AND BSD-3-Clause | see the module LICENSE; `third_party/forked/golang/LICENSE`: Copyright (c) 2009 The Go Authors |
| `k8s.io/client-go` | v0.37.1 | Apache-2.0 | see the module LICENSE |
| `k8s.io/klog/v2` | v2.140.0 | Apache-2.0 | see the module LICENSE |
| `k8s.io/kube-openapi` | v0.0.0-20260721132016-d427ff9ee9ad | Apache-2.0 AND BSD-3-Clause | see the module LICENSE; `pkg/internal/third_party/go-json-experiment/json/LICENSE`: Copyright (c) 2020 The Go Authors; `pkg/validation/spec/LICENSE` is a second Apache-2.0 text |
| `k8s.io/utils` | v0.0.0-20260626114624-be93311217bd | Apache-2.0 AND BSD-3-Clause | see the module LICENSE; `internal/third_party/forked/golang/LICENSE`: Copyright (c) 2012 The Go Authors |
| `sigs.k8s.io/controller-runtime` | v0.22.4 | Apache-2.0 | see the module LICENSE |
| `sigs.k8s.io/json` | v0.0.0-20250730193827-2d320260d730 | Apache-2.0 AND BSD-3-Clause | Copyright (c) 2009 The Go Authors |
| `sigs.k8s.io/randfill` | v1.0.0 | Apache-2.0 | Copyright 2014 The gofuzz Authors; Copyright 2025 The Kubernetes Authors |
| `sigs.k8s.io/structured-merge-diff/v6` | v6.4.2 | Apache-2.0 | see the module LICENSE |
| `sigs.k8s.io/yaml` | v1.6.0 | MIT AND BSD-3-Clause AND Apache-2.0 | Copyright (c) 2014 Sam Ghods; Copyright (c) 2012 The Go Authors.; Copyright (c) 2006-2010 Kirill Simonov; Copyright (c) 2006-2011 Kirill Simonov |

Modules whose Apache-2.0 license file names no copyright holder show "see the module
LICENSE". These modules ship a `NOTICE` file, which the image carries with the rest:
`github.com/go-openapi/jsonpointer`, `github.com/go-openapi/jsonreference`,
`go.yaml.in/yaml/v2`, `go.yaml.in/yaml/v3`, `google.golang.org/grpc`, `sigs.k8s.io/randfill`.

Three modules are licensed, in whole or in part, under MPL-2.0:
`github.com/hashicorp/go-cleanhttp`, `github.com/hashicorp/go-retryablehttp` and
`github.com/cyphar/filepath-securejoin` (dual-marked BSD-3-Clause and MPL-2.0 by file).
They are linked unmodified. Their source code is available at their module paths, at the
versions in the table: <https://github.com/hashicorp/go-cleanhttp> at v0.5.2,
<https://github.com/hashicorp/go-retryablehttp> at v0.7.8 and
<https://github.com/cyphar/filepath-securejoin> at v0.7.0, and from the Go module proxy
(`go mod download <module>@<version>`). The image repeats this, generated at build time
from the linked set, in `/usr/share/licenses/fetcher/MPL-2.0-SOURCE.txt`.

The two rehearsal Git test servers (`k8s/rehearsal/gittestserver`,
`k8s/image-automation/rehearsal/gittestserver`) use only the Go standard library and are
not published.

## 3. Base images

The published images are built on unmodified public base images, which keep their own
licenses and carry their own license material:

- `ghcr.io/urmanac/chudmax/fetcher`: `alpine:3.22` (Alpine Linux; a collection of packages
  under several licenses, including MIT for musl and GPL-2.0-only for BusyBox).
- `ghcr.io/urmanac/chudmax/tickets-mcp`: `python:3.12-alpine` (CPython under the Python
  Software Foundation License 2.0, on the same Alpine base).

## 4. Artifacts mirrored unmodified

`k8s/mirror/flux-mirror.yaml` and the `mirror-sync` workflow copy the following upstream
charts and images registry-to-registry into `ghcr.io/urmanac`, byte-for-byte and by digest,
with their upstream signatures and attestations. Nothing is rebuilt or modified, and none
of it is in this repository's source. They remain their authors' works under their own
licenses:

| Mirrored artifact | Upstream | License | Copyright |
|---|---|---|---|
| `charts/flagger`, `charts/loadtester`, `fluxcd/flagger`, `fluxcd/flagger-loadtester` | `github.com/fluxcd/flagger` | Apache-2.0 | as stated upstream |
| `charts/traefik` | `github.com/traefik/traefik-helm-chart` | Apache-2.0 | as stated upstream |
| `library/traefik` | `github.com/traefik/traefik` | MIT | Copyright (c) 2016-2020 Containous SAS; 2020-2025 Traefik Labs |
| `charts/kube-prometheus-stack` | `github.com/prometheus-community/helm-charts` | Apache-2.0 | as stated upstream |
| `nousresearch/hermes-agent` | `github.com/NousResearch/hermes-agent` | MIT | Copyright (c) 2025 Nous Research |

The mirrored images also contain their own dependencies and base layers, under those
components' licenses.

## 5. MIT license texts

The full notice of each MIT-licensed work named above.

### github.com/emicklei/go-restful/v3

```
Copyright (c) 2012,2013 Ernest Micklei

MIT License

Permission is hereby granted, free of charge, to any person obtaining
a copy of this software and associated documentation files (the
"Software"), to deal in the Software without restriction, including
without limitation the rights to use, copy, modify, merge, publish,
distribute, sublicense, and/or sell copies of the Software, and to
permit persons to whom the Software is furnished to do so, subject to
the following conditions:

The above copyright notice and this permission notice shall be
included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE
LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION
OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION
WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
```

### github.com/fxamacker/cbor/v2

```
MIT License

Copyright (c) 2019-present Faye Amacker

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### github.com/json-iterator/go

```
MIT License

Copyright (c) 2016 json-iterator

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### github.com/klauspost/cpuid/v2

```
The MIT License (MIT)

Copyright (c) 2015 Klaus Post

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### github.com/x448/float16

```
MIT License

Copyright (c) 2019 Montgomery Edwards⁴⁴⁸ and Faye Amacker

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### go.yaml.in/yaml/v3 (the files ported from libyaml; the whole LICENSE file)

```
This project is covered by two different licenses: MIT and Apache.

#### MIT License ####

The following files were ported to Go from C files of libyaml, and thus
are still covered by their original MIT license, with the additional
copyright staring in 2011 when the project was ported over:

    apic.go emitterc.go parserc.go readerc.go scannerc.go
    writerc.go yamlh.go yamlprivateh.go

Copyright (c) 2006-2010 Kirill Simonov
Copyright (c) 2006-2011 Kirill Simonov

Permission is hereby granted, free of charge, to any person obtaining a copy of
this software and associated documentation files (the "Software"), to deal in
the Software without restriction, including without limitation the rights to
use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies
of the Software, and to permit persons to whom the Software is furnished to do
so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

### Apache License ###

All the remaining project files are covered by the Apache license:

Copyright (c) 2011-2019 Canonical Ltd

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
```

### go.yaml.in/yaml/v2 (the files ported from libyaml; LICENSE.libyaml)

```
The following files were ported to Go from C files of libyaml, and thus
are still covered by their original copyright and license:

    apic.go
    emitterc.go
    parserc.go
    readerc.go
    scannerc.go
    writerc.go
    yamlh.go
    yamlprivateh.go

Copyright (c) 2006 Kirill Simonov

Permission is hereby granted, free of charge, to any person obtaining a copy of
this software and associated documentation files (the "Software"), to deal in
the Software without restriction, including without limitation the rights to
use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies
of the Software, and to permit persons to whom the Software is furnished to do
so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### sigs.k8s.io/yaml (the MIT part of its LICENSE, lines 1-21)

```
The MIT License (MIT)

Copyright (c) 2014 Sam Ghods

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### Traefik (mirrored image `library/traefik`)

```
The MIT License (MIT)

Copyright (c) 2016-2020 Containous SAS; 2020-2025 Traefik Labs

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
```

### Hermes Agent (mirrored image `nousresearch/hermes-agent`)

```
MIT License

Copyright (c) 2025 Nous Research

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

---

Third-Party Credentials and Fork Notice

Open-source forks and redistributions of Hermes Agent need their own Google
Cloud OAuth client and must not reuse Nous Research's Google Cloud OAuth Client
ID. A fork's or redistribution's own OAuth client will not get Connect with
Gemini access unless it is approved by Google. The MIT License above applies to
the software source code and does not grant permission to reuse Nous Research's
registered client credentials.
```

## 6. Strata and Mecris in the published images

| Image | Contains | License | Where its text is in the image |
|---|---|---|---|
| `ghcr.io/urmanac/chudmax/strata-page` | the Linux package of a `github.com/kingdonb/Strata` release, with the Python runtime and libraries it bundles | Strata: MIT; the bundled parts keep their own | `/opt/strata/LICENSE` |
| `ghcr.io/urmanac/chudmax/mecris-house` | seven files of `github.com/kingdonb/mecris`, and the Python packages in `k8s/mecris-house/requirements.txt` | Mecris: MIT; the packages keep their own | `/app/LICENSE.md`; each package's `dist-info` |

Both also carry their base image (Debian 13), whose parts keep their own licenses.
