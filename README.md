# Leafline Lab

**Does writing your own libraries make an ebook reader faster?**

**ASuite cut the median wait by 54%, BSuite by 12% and RSuite by 5.6%.** RattleSuite finished within 1% of general Rattle. FrankenSuite took 126.5% longer than general Rust, mostly on [illustrated books](results/#what-tuning-changed).

[Download for Linux x86-64](https://github.com/odcpw/leafline-lab/releases/latest/download/leafline-lab-linux-x86_64.tar.gz) · [Shareable chart](assets/reading-times.png) · [Compile times and memory](results/) · [Libraries](LIBRARIES.md)

## Reading speed

Median wait in **ms** over 36 rounds. **vs general** compares each suite with the same language’s general build. Negative means faster.

| # | Reader | Open | Find | Text | Rabbit | Jungle | Total | vs fastest | vs general |
| ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | Assembly · ASuite | 33.6 | 6.6 | 20.0 | 20.9 | 57.1 | **138.2** | 0% | −54.0% |
| 2 | Rust · RSuite | 60.4 | 12.6 | 17.2 | 20.2 | 46.4 | **157.3** | +14% | −5.6% |
| 3 | Rust · general | 66.1 | 14.4 | 19.0 | 21.0 | 46.5 | **166.7** | +21% | — |
| 4 | Blood · BSuite | 34.1 | 34.5 | 24.0 | 31.9 | 76.0 | **200.4** | +45% | −12.0% |
| 5 | Blood · general | 54.3 | 37.1 | 28.2 | 32.2 | 76.3 | **227.9** | +65% | — |
| 6 | Rattle · RattleSuite | 89.3 | 12.4 | 28.9 | 28.2 | 77.2 | **236.3** | +71% | −0.6% |
| 7 | Rattle · general | 89.6 | 11.7 | 28.2 | 28.6 | 79.5 | **237.7** | +72% | — |
| 8 | Assembly · general | 94.1 | 20.0 | 27.3 | 39.9 | 118.9 | **300.2** | +117% | — |
| 9 | Rust · FrankenSuite | 93.1 | 24.4 | 31.8 | 60.2 | 168.7 | **377.5** | +173% | +126.5% |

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
