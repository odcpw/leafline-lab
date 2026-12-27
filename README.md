# Leafline Lab

**Does writing your own libraries make an ebook reader faster?**

**ASuite cut the median wait by 57% and BSuite by 20%.** RSuite and RattleSuite were effectively tied with their general builds on this busy laptop. FrankenSuite improved by [39% over its previous version](results/#what-tuning-changed) but still took the longest.

[Download for Linux x86-64](https://github.com/odcpw/leafline-lab/releases/download/lab-3/leafline-lab-linux-x86_64.tar.gz) · [Shareable chart](assets/reading-times.png) · [Compile times and memory](results/) · [Libraries](LIBRARIES.md)

## Reading speed

Median wait in **ms** over 36 rounds. **vs general** compares each suite with the same language’s general build. Negative means faster.

| # | Reader | Open | Find | Text | Rabbit | Jungle | Total | vs fastest | vs general |
| ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | Assembly · ASuite | 55.8 | 11.8 | 26.4 | 31.0 | 93.5 | **229.8** | 0% | −57.1% |
| 2 | Rust · general | 101.6 | 19.9 | 28.0 | 32.8 | 80.4 | **276.8** | +20% | — |
| 3 | Rust · RSuite | 100.5 | 21.6 | 27.7 | 32.0 | 81.5 | **280.5** | +22% | +1.3% |
| 4 | Blood · BSuite | 55.7 | 54.1 | 39.1 | 52.5 | 129.8 | **326.7** | +42% | −20.0% |
| 5 | Blood · general | 97.2 | 54.8 | 47.6 | 59.7 | 132.5 | **408.3** | +78% | — |
| 6 | Rattle · RattleSuite | 150.4 | 19.6 | 46.9 | 53.0 | 146.7 | **451.3** | +96% | −1.6% |
| 7 | Rattle · general | 153.0 | 17.6 | 47.1 | 54.5 | 157.3 | **458.6** | +100% | — |
| 8 | Assembly · general | 160.3 | 30.5 | 40.8 | 70.2 | 220.0 | **536.0** | +133% | — |
| 9 | Rust · FrankenSuite | 153.8 | 34.8 | 46.2 | 98.3 | 304.0 | **642.2** | +179% | +132.0% |

**Open** and **Find** use *The Wind in the Willows*. **Text** searches *Moby-Dick* twice. **Rabbit** and **Jungle** include page turns and enlarging illustrations.

[How we timed it](bench/) · [Results by task](results/#extra-wait-by-task) · [How consistent were the wins?](results/measurements.md#how-often-did-the-second-build-win)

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
