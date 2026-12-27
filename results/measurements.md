# Leafline results

36 measured rounds per build. Times are medians in milliseconds. Lower is faster.

## The Wind in the Willows

| Build | First text | Text + PNG | Cached text | Page | Find | Inspect |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: |
| rust | 21.129 | 101.565 | 18.330 | 0.535 | 0.861 | 94.129 |
| blood | 97.040 | 97.171 | 52.079 | 0.377 | 1.788 | 88.963 |
| rattle | 152.786 | 153.015 | 16.031 | 0.611 | 0.808 | 145.754 |
| assembly | 32.178 | 160.256 | 30.035 | 0.127 | 0.132 | 140.929 |
| frankensuite | 34.646 | 153.790 | 29.703 | 1.704 | 3.383 | 141.112 |
| rsuite | 21.370 | 100.530 | 20.466 | 0.394 | 0.515 | 97.101 |
| bsuite | 55.544 | 55.685 | 52.360 | 0.380 | 0.367 | 53.034 |
| rattlesuite | 150.175 | 150.397 | 17.127 | 0.786 | 1.163 | 157.128 |
| asuite | 11.478 | 55.758 | 11.480 | 0.121 | 0.102 | 55.792 |

## Moby-Dick

| Build | Open | Find 1 | Jump 1 | Find 2 | Jump 2 |
| :--- | ---: | ---: | ---: | ---: | ---: |
| rust | 23.438 | 1.174 | 0.636 | 1.078 | 0.557 |
| blood | 37.878 | 4.649 | 0.238 | 5.267 | 0.262 |
| rattle | 25.394 | 2.342 | 8.390 | 2.354 | 8.185 |
| assembly | 28.947 | 0.115 | 2.921 | 0.103 | 4.732 |
| frankensuite | 35.712 | 4.630 | 1.909 | 0.831 | 2.096 |
| rsuite | 24.692 | 0.787 | 0.401 | 0.800 | 0.415 |
| bsuite | 34.425 | 1.058 | 0.246 | 2.219 | 0.261 |
| rattlesuite | 22.548 | 2.721 | 7.438 | 3.273 | 7.380 |
| asuite | 17.775 | 0.080 | 1.694 | 0.084 | 1.773 |

## The Tale of Peter Rabbit

| Build | Cover | First picture | Second picture | Enlarge | CPU |
| :--- | ---: | ---: | ---: | ---: | ---: |
| rust | 23.856 | 5.619 | 1.300 | 0.536 | 26.729 |
| blood | 40.919 | 13.501 | 1.837 | 0.834 | 52.773 |
| rattle | 30.690 | 17.979 | 3.387 | 0.257 | 42.346 |
| assembly | 47.983 | 20.612 | 1.683 | 0.390 | 65.994 |
| frankensuite | 57.410 | 32.828 | 3.417 | 1.306 | 90.802 |
| rsuite | 23.829 | 6.310 | 1.245 | 0.494 | 26.899 |
| bsuite | 36.717 | 12.876 | 1.675 | 0.912 | 46.669 |
| rattlesuite | 30.583 | 16.138 | 3.124 | 0.304 | 36.506 |
| asuite | 22.686 | 8.215 | 1.081 | 0.411 | 25.861 |

## The Jungle Book

| Build | Cover | First picture | Second picture | Enlarge | CPU |
| :--- | ---: | ---: | ---: | ---: | ---: |
| rust | 28.666 | 25.450 | 18.015 | 0.455 | 60.778 |
| blood | 62.870 | 38.593 | 33.818 | 1.152 | 117.513 |
| rattle | 46.050 | 59.917 | 46.854 | 0.212 | 118.291 |
| assembly | 55.180 | 85.575 | 65.321 | 8.904 | 200.186 |
| frankensuite | 64.398 | 127.511 | 102.261 | 1.055 | 286.342 |
| rsuite | 31.034 | 31.369 | 19.884 | 0.498 | 64.496 |
| bsuite | 61.550 | 36.610 | 30.992 | 1.144 | 119.148 |
| rattlesuite | 43.939 | 51.799 | 42.337 | 0.206 | 112.429 |
| asuite | 25.539 | 34.994 | 25.732 | 8.763 | 70.096 |

## Returning to a book

| Build | Bookmark | Save note | Reopen | Read notes |
| :--- | ---: | ---: | ---: | ---: |
| rust | 0.365 | 0.790 | 20.896 | 0.207 |
| blood | 0.272 | 0.388 | 56.985 | 0.178 |
| rattle | 0.439 | 0.444 | 17.863 | 0.127 |
| assembly | 0.111 | 0.129 | 34.245 | 0.278 |
| frankensuite | 1.834 | 2.160 | 32.689 | 0.427 |
| rsuite | 0.290 | 0.569 | 19.783 | 0.200 |
| bsuite | 0.275 | 0.451 | 55.002 | 0.186 |
| rattlesuite | 0.362 | 0.390 | 16.292 | 0.122 |
| asuite | 0.112 | 0.122 | 9.645 | 0.255 |

## Reading times by block

Each column shows the median total wait over one block. Every reader appears in every position once per block.

| Build | Forward | Reverse | Forward 2 | Reverse 2 |
| :--- | ---: | ---: | ---: | ---: |
| rust | 264.4 | 168.4 | 239.4 | 410.4 |
| blood | 373.3 | 268.0 | 410.1 | 594.7 |
| rattle | 399.8 | 239.3 | 450.4 | 610.8 |
| assembly | 523.9 | 304.5 | 532.8 | 774.9 |
| frankensuite | 649.4 | 383.0 | 797.6 | 842.0 |
| rsuite | 288.8 | 158.2 | 288.5 | 343.3 |
| bsuite | 317.8 | 204.2 | 361.0 | 563.1 |
| rattlesuite | 392.5 | 239.6 | 471.9 | 674.4 |
| asuite | 204.7 | 138.8 | 223.9 | 396.8 |

## Memory, file sizes and processor time

Memory values are in MiB. The shared files column counts whole mapped library files once per process. The CPU columns cover the whole interactive run, including saving state and exiting.

| Build | Executable | Shared files | Idle RSS | Idle PSS | Find RSS | Fresh CPU ms | Cached CPU ms |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| rust | 10.372 | 5.394 | 12.68 | 9.01 | 13.14 | 98.08 | 19.05 |
| blood | 3.534 | 18.411 | 31.27 | 25.70 | 31.27 | 91.30 | 54.52 |
| rattle | 1.043 | 0.000 | 5.74 | 5.74 | 5.75 | 148.43 | 15.90 |
| assembly | 0.147 | 78.338 | 21.04 | 11.23 | 21.04 | 156.36 | 32.82 |
| frankensuite | 56.906 | 3.747 | 41.33 | 38.73 | 43.01 | 151.51 | 32.71 |
| rsuite | 8.767 | 3.747 | 9.63 | 7.34 | 9.63 | 94.96 | 19.65 |
| bsuite | 3.534 | 18.411 | 31.24 | 25.73 | 31.24 | 56.22 | 53.25 |
| rattlesuite | 1.043 | 0.000 | 5.75 | 5.75 | 5.75 | 149.77 | 17.04 |
| asuite | 0.512 | 0.000 | 2.97 | 2.97 | 2.98 | 51.43 | 11.66 |

## Memory while viewing the enlarged image (MiB)

| Build | Rabbit RSS | Rabbit PSS | Jungle RSS | Jungle PSS |
| :--- | ---: | ---: | ---: | ---: |
| rust | 12.54 | 8.85 | 17.95 | 14.26 |
| blood | 16.12 | 10.52 | 33.28 | 27.71 |
| rattle | 12.62 | 12.62 | 34.20 | 34.20 |
| assembly | 21.69 | 11.56 | 28.72 | 18.64 |
| frankensuite | 45.68 | 43.04 | 59.28 | 56.63 |
| rsuite | 9.37 | 7.04 | 14.91 | 12.60 |
| bsuite | 16.12 | 10.53 | 33.31 | 27.73 |
| rattlesuite | 12.62 | 12.62 | 34.20 | 34.20 |
| asuite | 2.41 | 2.41 | 6.48 | 6.48 |

## How often did the second build win?

For each pair, compare the five-task totals within the same round. Negative percentages mean the second build finished faster. The range covers the middle half of the paired changes. The main chart compares the two median totals, so its percentages can differ from the median of these per-round changes.

| Pair | Median change | Middle half | Wins |
| :--- | ---: | ---: | ---: |
| rust → frankensuite | +129.2% | +107.2% to +187.5% | 1/36 |
| rust → rsuite | -1.0% | -19.3% to +20.4% | 19/36 |
| blood → bsuite | -11.0% | -30.2% to +3.2% | 26/36 |
| assembly → asuite | -54.6% | -65.1% to -42.8% | 36/36 |
| rattle → rattlesuite | +0.0% | -16.3% to +21.1% | 18/36 |
| frankensuite → rsuite | -58.8% | -62.7% to -56.9% | 36/36 |
