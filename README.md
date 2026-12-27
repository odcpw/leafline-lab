# Leafline Lab

**Does writing your own libraries make an ebook reader faster?**

**Assembly with ASuite was fastest.** Compared with the general build in each language, ASuite cut the wait by 55%, BSuite by 12% and RSuite by 6%. Rattle was effectively tied. [Paired results](results/measurements.md#how-often-did-the-second-build-win)

[Download for Linux x86-64](https://github.com/odcpw/leafline-lab/releases/download/lab-2/leafline-lab-linux-x86_64.tar.gz) · [Shareable chart](assets/reading-times.png) · [Compile times and memory](results/) · [Libraries](LIBRARIES.md)

## Reading speed

Median wait in milliseconds over 18 rounds on one laptop. **+%** shows how much longer each total took than the fastest build.

| # | Reader | Open | Find | Text | Rabbit | Jungle | Total | vs fastest |
| ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | Assembly · ASuite | 33.9 | 6.9 | 18.2 | 20.7 | 57.9 | **137.4** | 0% |
| 2 | Rust · RSuite | 60.7 | 12.9 | 17.3 | 20.0 | 47.0 | **156.9** | +14% |
| 3 | Rust · general | 66.6 | 14.6 | 18.7 | 20.9 | 46.7 | **166.5** | +21% |
| 4 | Blood · BSuite | 34.8 | 34.9 | 22.9 | 31.9 | 76.4 | **199.9** | +45% |
| 5 | Blood · general | 55.3 | 37.3 | 27.8 | 31.5 | 76.1 | **227.3** | +65% |
| 6 | Rattle · RattleSuite | 89.6 | 11.7 | 27.6 | 28.5 | 78.4 | **235.4** | +71% |
| 7 | Rattle · general | 90.0 | 11.4 | 27.1 | 28.8 | 80.4 | **237.5** | +73% |
| 8 | Assembly · general | 95.5 | 20.4 | 26.4 | 40.4 | 121.2 | **302.8** | +120% |
| 9 | Rust · FrankenSuite | 97.5 | 26.9 | 37.7 | 170.3 | 401.3 | **732.9** | +433% |

- **Open** starts *The Wind in the Willows* and saves the cover. **Find** reopens it, turns a page and searches.
- **Text** opens *Moby-Dick* and jumps to two search results.
- **Rabbit** and **Jungle** each open an illustrated book, turn two pages and enlarge a picture.

**Total** adds the five waits in each round before taking the median. Pictures count heavily. [How we measured](bench/) · [100-book search](results/#searching-100-books)

<details>
<summary>Extra wait compared with the fastest reader for each task</summary>

| Reader | Open | Find | Text | Rabbit | Jungle |
| --- | ---: | ---: | ---: | ---: | ---: |
| Assembly · ASuite | **0%** | **0%** | +5% | +3% | +24% |
| Rust · RSuite | +79% | +86% | **0%** | **0%** | +1% |
| Rust · general | +96% | +110% | +8% | +4% | **0%** |
| Blood · BSuite | +2% | +403% | +32% | +59% | +64% |
| Blood · general | +63% | +438% | +61% | +57% | +63% |
| Rattle · RattleSuite | +164% | +69% | +60% | +42% | +68% |
| Rattle · general | +165% | +64% | +57% | +43% | +72% |
| Assembly · general | +181% | +194% | +53% | +102% | +160% |
| Rust · FrankenSuite | +187% | +287% | +118% | +750% | +760% |

</details>

## Try it

Unpack the download and enter `leafline-lab`. It includes the source for all nine builds, [100 public-domain books](assets/BOOK-LICENSE.md) and three ready-to-run readers for x86-64-v3 Linux. Use Python 3.11+ and a Kitty-compatible terminal for pictures.

```sh
./leafline try asuite jungle
./leafline try rattle rabbit
./leafline try rattlesuite moby
```

**Space** turns a page, **i** enlarges an illustration, **/** searches and **q** quits. Each demo uses a temporary profile.

Build from source · [Rust](rust/) · [Blood](blood/) · [Rattle](rattle/) · [Assembly](assembly/)

All nine passed the same reading checks. The [feature limits](results/#what-matched) include Rattle’s keyboard-only interface. [Source notices](NOTICE.md)
