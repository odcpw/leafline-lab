# Leafline Lab

One terminal ebook reader. Four languages. Thirteen builds.

Does writing your own libraries make reading faster? **Optimized assembly led overall.** Blood nearly matched it on a new book. Rattle was quick once the cover was cached.

[Download for Linux x86-64](https://github.com/odcpw/leafline-lab/releases/download/lab-1/leafline-lab-linux-x86_64.tar.gz) · [Chart](assets/reading-times.png) · [Compile times and memory](results/) · [How we measured](bench/)

## Try it

Unpack the download, enter `leafline-lab` and run `./leafline try`. Press **Space** to turn a page, **/** to find `sixpence` and **q** to quit.

The download includes the source for all 13 builds, a sample book and five ready-to-run builds marked ★. Requires x86-64-v3 Linux and Python 3.11+.

Build from source · [Assembly](assembly/) · [Blood](blood/) · [Rattle](rattle/) · [Rust](rust/)

## Which build responds fastest?

1. **New book** — Open *The Wind in the Willows* and prepare its cover.
2. **Page + find** — Open with the cover cached, turn a page and find “sixpence”.
3. **Text file** — Open a long text file, search twice and jump to both hits.

Median wait in **milliseconds** over 26 rounds on one laptop. Lower is faster.

| # | Build | New book | Page + find | Text file | Total |
| ---: | :--- | ---: | ---: | ---: | ---: |
| 1 | [Assembly · ASuite optimized](assembly/) ★ | 34.2 | 6.2 | 12.8 | **53.0** |
| 2 | [Assembly · ASuite](assembly/) ★ | 37.8 | 10.9 | 11.5 | **60.2** |
| 3 | [Blood · BSuite](blood/) | 34.8 | 34.6 | 14.2 | **83.1** |
| 4 | [Blood · original](blood/) | 55.3 | 36.4 | 14.1 | **105.0** |
| 5 | [Rattle · RattleSuite](rattle/) ★ | 91.0 | 10.9 | 12.5 | **114.2** |
| 6 | [Rust · RSuite + shelf](rust/) | 62.8 | 16.0 | 39.2 | **117.9** |
| 7 | [Rust · RSuite](rust/) | 69.3 | 22.8 | 47.6 | **138.9** |
| 8 | [Assembly · system](assembly/) | 98.8 | 26.3 | 20.3 | **145.0** |
| 9 | [Rattle · scalar](rattle/) ★ | 157.0 | 10.9 | 12.5 | **179.5** |
| 10 | [Rust · FrankenSuite](rust/) | 99.0 | 28.8 | 55.3 | **183.2** |
| 11 | [Rattle · original](rattle/) ★ | 160.5 | 11.2 | 12.1 | **183.5** |
| 12 | [Rust · original](rust/) | 83.5 | 82.2 | 47.9 | **213.6** |
| 13 | [Rust · FrankenSearch](rust/) | 83.5 | 87.9 | 54.7 | **225.8** |

We added the three waits in each round, then took the median. Close finishes can swap places. The ranking covers these tasks only. [Feature differences](results/#coverage)

Run `./leafline rank` for the build names. `./leafline try rattlesuite` opens a temporary profile. If a build is missing, `try` builds it locally and may download dependencies.
