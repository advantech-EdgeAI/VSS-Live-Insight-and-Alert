// push-layers: build a model image = <base layers of a Harbor model image> + the small
// layers written by build/split-model-layer.py, and push it to Docker Hub with many
// uploads at once (from the office each connection to Docker Hub gets only ~150 KB/s).
//
//	GODEBUG=http2client=0 go run . -src 172.17.4.45:5000/vss3.3-offline/models/x:tag \
//	    -layers DIR -dst docker.io/ispsae/vss-3.3-offline-bundle:models-x-tag [-jobs 40]
//
// Docker Hub credentials come from the Docker credential store (docker login).
package main

import (
	"crypto/tls"
	"flag"
	"log"
	"net/http"
	"path/filepath"
	"sort"
	"time"

	"github.com/google/go-containerregistry/pkg/authn"
	"github.com/google/go-containerregistry/pkg/name"
	v1 "github.com/google/go-containerregistry/pkg/v1"
	"github.com/google/go-containerregistry/pkg/v1/empty"
	"github.com/google/go-containerregistry/pkg/v1/mutate"
	"github.com/google/go-containerregistry/pkg/v1/remote"
	"github.com/google/go-containerregistry/pkg/v1/tarball"
	"github.com/google/go-containerregistry/pkg/v1/types"
)

func main() {
	src := flag.String("src", "", "Harbor model image (its last layer is replaced)")
	dir := flag.String("layers", "", "directory with layer-NNN.tar.gz")
	dst := flag.String("dst", "", "destination tag")
	jobs := flag.Int("jobs", 40, "concurrent uploads")
	flag.Parse()

	srcRef, err := name.ParseReference(*src, name.Insecure)
	check(err)
	// Harbor has a self-signed certificate
	tr := http.DefaultTransport.(*http.Transport).Clone()
	tr.TLSClientConfig = &tls.Config{InsecureSkipVerify: true}
	orig, err := remote.Image(srcRef, remote.WithTransport(tr))
	check(err)
	cfg, err := orig.ConfigFile()
	check(err)
	ls, err := orig.Layers()
	check(err)

	c := cfg.DeepCopy()
	c.RootFS.DiffIDs = nil
	c.History = nil
	img := mutate.ConfigMediaType(mutate.MediaType(empty.Image, types.OCIManifestSchema1), types.OCIConfigJSON)
	img, err = mutate.ConfigFile(img, c)
	check(err)
	img, err = mutate.AppendLayers(img, ls[:len(ls)-1]...)
	check(err)

	files, _ := filepath.Glob(filepath.Join(*dir, "layer-*.tar.gz"))
	sort.Strings(files)
	if len(files) == 0 || len(files)+len(ls) > 120 {
		log.Fatalf("%d layer files (need 1..%d)", len(files), 120-len(ls))
	}
	var add []v1.Layer
	for _, f := range files {
		l, err := tarball.LayerFromFile(f, tarball.WithMediaType(types.OCILayer))
		check(err)
		add = append(add, l)
	}
	img, err = mutate.AppendLayers(img, add...)
	check(err)

	dstRef, err := name.ParseReference(*dst)
	check(err)
	prog := make(chan v1.Update, 100)
	go func() {
		last := time.Now()
		for u := range prog {
			if time.Since(last) > time.Minute || u.Complete == u.Total {
				log.Printf("%.2f / %.2f GB", float64(u.Complete)/1e9, float64(u.Total)/1e9)
				last = time.Now()
			}
		}
	}()
	log.Printf("pushing %d + %d layers to %s, %d at once", len(ls)-1, len(add), dstRef, *jobs)
	check(remote.Write(dstRef, img, remote.WithAuthFromKeychain(authn.DefaultKeychain),
		remote.WithJobs(*jobs), remote.WithProgress(prog)))
	d, _ := img.Digest()
	log.Printf("done %s@%s", dstRef, d)
}

func check(err error) {
	if err != nil {
		log.Fatal(err)
	}
}
