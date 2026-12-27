# Leafline results

26 measured rounds per build. Times are medians in milliseconds. Lower is faster.

## EPUB with illustrated cover

| Build | First text | Text + PNG | Cached text | Page | Find | Inspect |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: |
| rust | 83.495 | 83.533 | 79.992 | 1.229 | 0.809 | 75.013 |
| rsuite | 69.314 | 69.348 | 20.457 | 1.380 | 0.459 | 59.746 |
| rsuite-shelf | 62.760 | 62.796 | 14.834 | 0.411 | 0.425 | 59.134 |
| frankensearch | 83.422 | 83.458 | 79.549 | 1.416 | 6.513 | 74.341 |
| frankensuite | 98.924 | 98.964 | 21.147 | 1.191 | 6.183 | 89.187 |
| blood | 55.221 | 55.259 | 34.632 | 0.276 | 1.136 | 55.242 |
| bsuite | 34.743 | 34.771 | 33.796 | 0.302 | 0.342 | 33.949 |
| assembly | 98.798 | 98.836 | 24.737 | 0.171 | 1.195 | 98.833 |
| asuite | 37.722 | 37.761 | 9.578 | 0.180 | 0.677 | 36.141 |
| next | 7.305 | 34.151 | 5.956 | 0.114 | 0.094 | 31.067 |
| rattle | 160.423 | 160.460 | 9.574 | 0.380 | 0.866 | 162.093 |
| scalar | 156.990 | 157.028 | 9.390 | 0.341 | 0.887 | 158.042 |
| rattlesuite | 90.936 | 90.977 | 9.661 | 0.380 | 0.787 | 91.158 |

## Generated TXT, two different queries in one session

| Build | Open | Find 1 | Jump 1 | Find 2 | Jump 2 |
| :--- | ---: | ---: | ---: | ---: | ---: |
| rust | 42.898 | 0.847 | 1.570 | 0.686 | 1.576 |
| rsuite | 42.586 | 0.431 | 1.638 | 0.588 | 1.494 |
| rsuite-shelf | 36.538 | 0.510 | 0.352 | 0.876 | 0.437 |
| frankensearch | 42.897 | 8.081 | 1.224 | 0.777 | 1.323 |
| frankensuite | 42.786 | 8.294 | 1.204 | 0.972 | 1.243 |
| blood | 12.315 | 0.296 | 0.165 | 0.519 | 0.181 |
| bsuite | 12.299 | 0.342 | 0.148 | 0.653 | 0.183 |
| assembly | 14.861 | 0.546 | 0.481 | 2.363 | 1.673 |
| asuite | 8.132 | 0.744 | 0.561 | 0.632 | 0.625 |
| next | 6.570 | 0.088 | 0.674 | 0.083 | 0.781 |
| rattle | 6.769 | 0.407 | 1.878 | 0.624 | 2.036 |
| scalar | 6.808 | 0.436 | 2.235 | 0.596 | 2.220 |
| rattlesuite | 6.645 | 0.383 | 2.223 | 0.599 | 2.305 |

## First text and thumbnail ready, by block

Both blocks ran on the same CPU. Many times fell in the second block. Use the paired changes below when comparing builds.

| Build | Forward | Reverse |
| :--- | ---: | ---: |
| rust | 89.774 | 82.789 |
| rsuite | 74.572 | 68.438 |
| rsuite-shelf | 68.067 | 62.005 |
| frankensearch | 88.018 | 82.594 |
| frankensuite | 102.032 | 98.687 |
| blood | 70.541 | 54.762 |
| bsuite | 41.059 | 34.268 |
| assembly | 101.847 | 97.970 |
| asuite | 43.796 | 37.362 |
| next | 48.315 | 33.684 |
| rattle | 180.639 | 159.808 |
| scalar | 200.330 | 155.861 |
| rattlesuite | 106.669 | 90.387 |

## Memory, file sizes and processor time

Memory values are in MiB. The shared files column counts whole mapped library files once per process. The CPU columns cover the whole interactive run, including saving state and exiting.

| Build | Executable | Shared files | Idle RSS | Idle PSS | Find RSS | Fresh CPU ms | Cached CPU ms |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| rust | 56.501 | 3.747 | 51.82 | 49.18 | 53.23 | 84.62 | 83.60 |
| rsuite | 54.831 | 3.747 | 39.91 | 37.25 | 40.78 | 68.79 | 23.13 |
| rsuite-shelf | 9.680 | 3.747 | 11.03 | 8.53 | 11.07 | 62.09 | 15.52 |
| frankensearch | 56.763 | 3.747 | 51.83 | 49.18 | 59.99 | 83.48 | 88.15 |
| frankensuite | 56.886 | 3.747 | 41.18 | 38.55 | 49.25 | 98.71 | 29.88 |
| blood | 3.522 | 18.411 | 31.27 | 26.54 | 31.27 | 55.38 | 36.33 |
| bsuite | 3.526 | 18.411 | 31.22 | 26.48 | 31.22 | 35.49 | 34.86 |
| assembly | 0.131 | 78.338 | 21.29 | 10.84 | 21.29 | 98.99 | 26.12 |
| asuite | 0.504 | 0.000 | 2.45 | 2.45 | 2.48 | 36.74 | 9.89 |
| next | 0.512 | 0.000 | 2.97 | 2.97 | 2.98 | 32.57 | 6.69 |
| rattle | 0.956 | 0.000 | 5.72 | 5.72 | 5.79 | 160.61 | 9.83 |
| scalar | 1.019 | 0.000 | 5.78 | 5.78 | 5.79 | 157.01 | 9.89 |
| rattlesuite | 1.020 | 0.000 | 5.78 | 5.78 | 5.79 | 91.64 | 9.83 |

## Within-round changes

Each row compares the second build with the first. Negative changes favor the second build. The ranges show the middle half of paired percentage changes. Wins count strictly lower values.

| Pair | Measure | Median change | Middle half | Wins |
| :--- | ---: | ---: | ---: | ---: |
| rust → frankensearch | First text | -0.2% | -2.4% to +2.0% | 14/26 |
| rust → frankensearch | Text + PNG | -0.2% | -2.3% to +2.0% | 14/26 |
| rust → frankensearch | Cached text | +0.2% | -4.8% to +1.2% | 13/26 |
| rust → frankensearch | Page | +7.4% | -5.1% to +24.1% | 8/26 |
| rust → frankensearch | Find | +745.6% | +586.9% to +874.2% | 0/26 |
| rust → frankensearch | Inspect | -0.4% | -5.5% to +1.5% | 15/26 |
| rust → frankensearch | TXT Find 1 | +872.8% | +765.7% to +1051.8% | 0/26 |
| rust → frankensearch | TXT Find 2 | +12.9% | -11.9% to +51.9% | 10/26 |
| rust → frankensearch | Idle PSS | +0.1% | -0.2% to +0.7% | 12/26 |
| frankensearch → frankensuite | First text | +18.9% | +16.2% to +20.7% | 3/26 |
| frankensearch → frankensuite | Text + PNG | +18.9% | +16.2% to +20.7% | 3/26 |
| frankensearch → frankensuite | Cached text | -73.5% | -73.8% to -73.0% | 26/26 |
| frankensearch → frankensuite | Page | -6.0% | -20.4% to +2.1% | 18/26 |
| frankensearch → frankensuite | Find | -0.3% | -9.9% to +8.8% | 14/26 |
| frankensearch → frankensuite | Inspect | +19.5% | +18.7% to +21.9% | 2/26 |
| frankensearch → frankensuite | TXT Find 1 | +1.2% | -4.3% to +10.1% | 12/26 |
| frankensearch → frankensuite | TXT Find 2 | +25.1% | -12.3% to +74.7% | 11/26 |
| frankensearch → frankensuite | Idle PSS | -21.7% | -22.0% to -21.3% | 26/26 |
| rust → frankensuite | First text | +18.0% | +15.2% to +20.5% | 3/26 |
| rust → frankensuite | Text + PNG | +18.0% | +15.2% to +20.5% | 3/26 |
| rust → frankensuite | Cached text | -73.5% | -74.8% to -73.0% | 26/26 |
| rust → frankensuite | Page | -2.1% | -9.4% to +4.7% | 15/26 |
| rust → frankensuite | Find | +736.8% | +598.9% to +894.6% | 0/26 |
| rust → frankensuite | Inspect | +19.7% | +14.4% to +22.2% | 5/26 |
| rust → frankensuite | TXT Find 1 | +923.5% | +734.4% to +1112.3% | 0/26 |
| rust → frankensuite | TXT Find 2 | +24.1% | -9.6% to +95.1% | 8/26 |
| rust → frankensuite | Idle PSS | -21.5% | -22.1% to -21.1% | 26/26 |
| rust → rsuite | First text | -17.5% | -20.0% to -16.5% | 24/26 |
| rust → rsuite | Text + PNG | -17.5% | -20.0% to -16.5% | 24/26 |
| rust → rsuite | Cached text | -74.7% | -77.2% to -74.2% | 26/26 |
| rust → rsuite | Page | +7.8% | -8.8% to +28.6% | 10/26 |
| rust → rsuite | Find | -44.4% | -57.2% to -20.6% | 22/26 |
| rust → rsuite | Inspect | -20.7% | -27.0% to -19.1% | 26/26 |
| rust → rsuite | TXT Find 1 | -44.5% | -55.8% to -27.6% | 23/26 |
| rust → rsuite | TXT Find 2 | -8.4% | -21.8% to +15.8% | 16/26 |
| rust → rsuite | Idle PSS | -24.4% | -24.5% to -24.2% | 26/26 |
| rsuite → rsuite-shelf | First text | -9.2% | -13.1% to -7.1% | 23/26 |
| rsuite → rsuite-shelf | Text + PNG | -9.2% | -13.1% to -7.1% | 23/26 |
| rsuite → rsuite-shelf | Cached text | -27.2% | -29.8% to -25.5% | 23/26 |
| rsuite → rsuite-shelf | Page | -69.4% | -74.5% to -63.4% | 25/26 |
| rsuite → rsuite-shelf | Find | -11.0% | -29.2% to +7.8% | 16/26 |
| rsuite → rsuite-shelf | Inspect | -0.9% | -2.6% to +0.4% | 18/26 |
| rsuite → rsuite-shelf | TXT Find 1 | +4.3% | -4.8% to +29.7% | 11/26 |
| rsuite → rsuite-shelf | TXT Find 2 | +11.4% | -2.0% to +57.6% | 8/26 |
| rsuite → rsuite-shelf | Idle PSS | -77.1% | -77.2% to -76.9% | 26/26 |
| rust → rsuite-shelf | First text | -24.8% | -26.7% to -23.5% | 25/26 |
| rust → rsuite-shelf | Text + PNG | -24.8% | -26.7% to -23.5% | 25/26 |
| rust → rsuite-shelf | Cached text | -81.7% | -83.1% to -81.3% | 26/26 |
| rust → rsuite-shelf | Page | -68.6% | -73.0% to -61.8% | 25/26 |
| rust → rsuite-shelf | Find | -47.5% | -61.5% to -31.9% | 23/26 |
| rust → rsuite-shelf | Inspect | -21.8% | -23.2% to -19.7% | 24/26 |
| rust → rsuite-shelf | TXT Find 1 | -37.5% | -53.9% to -21.8% | 23/26 |
| rust → rsuite-shelf | TXT Find 2 | +6.0% | -22.6% to +65.0% | 11/26 |
| rust → rsuite-shelf | Idle PSS | -82.7% | -82.7% to -82.5% | 26/26 |
| blood → bsuite | First text | -37.6% | -38.7% to -36.4% | 26/26 |
| blood → bsuite | Text + PNG | -37.6% | -38.7% to -36.4% | 26/26 |
| blood → bsuite | Cached text | -3.6% | -4.6% to -1.5% | 24/26 |
| blood → bsuite | Page | -2.1% | -14.7% to +21.4% | 14/26 |
| blood → bsuite | Find | -74.9% | -81.2% to -59.6% | 25/26 |
| blood → bsuite | Inspect | -38.6% | -40.1% to -38.2% | 26/26 |
| blood → bsuite | TXT Find 1 | +17.1% | +5.3% to +36.1% | 4/26 |
| blood → bsuite | TXT Find 2 | +56.2% | +10.2% to +76.4% | 3/26 |
| blood → bsuite | Idle PSS | -0.2% | -0.4% to -0.1% | 20/26 |
| bsuite → next | First text | -80.5% | -81.4% to -77.7% | 26/26 |
| bsuite → next | Text + PNG | -1.8% | -3.3% to +1.8% | 16/26 |
| bsuite → next | Cached text | -82.4% | -82.9% to -81.8% | 26/26 |
| bsuite → next | Page | -61.1% | -74.3% to -53.5% | 25/26 |
| bsuite → next | Find | -71.8% | -81.4% to -61.4% | 26/26 |
| bsuite → next | Inspect | -8.8% | -10.4% to -5.7% | 22/26 |
| bsuite → next | TXT Find 1 | -74.8% | -85.0% to -67.9% | 26/26 |
| bsuite → next | TXT Find 2 | -89.9% | -93.7% to -81.1% | 23/26 |
| bsuite → next | Idle PSS | -88.8% | -88.8% to -88.8% | 26/26 |
| frankensuite → rsuite-shelf | First text | -37.0% | -37.5% to -35.6% | 25/26 |
| frankensuite → rsuite-shelf | Text + PNG | -36.9% | -37.5% to -35.6% | 25/26 |
| frankensuite → rsuite-shelf | Cached text | -29.8% | -32.5% to -28.5% | 25/26 |
| frankensuite → rsuite-shelf | Page | -67.9% | -71.2% to -60.1% | 25/26 |
| frankensuite → rsuite-shelf | Find | -93.4% | -94.9% to -92.2% | 26/26 |
| frankensuite → rsuite-shelf | Inspect | -34.1% | -35.7% to -32.7% | 25/26 |
| frankensuite → rsuite-shelf | TXT Find 1 | -94.3% | -95.0% to -92.2% | 26/26 |
| frankensuite → rsuite-shelf | TXT Find 2 | -10.3% | -45.1% to +17.2% | 16/26 |
| frankensuite → rsuite-shelf | Idle PSS | -77.8% | -78.0% to -77.7% | 26/26 |
| assembly → asuite | First text | -61.7% | -62.4% to -61.2% | 26/26 |
| assembly → asuite | Text + PNG | -61.7% | -62.3% to -61.2% | 26/26 |
| assembly → asuite | Cached text | -61.0% | -62.2% to -60.4% | 26/26 |
| assembly → asuite | Page | +4.8% | -21.3% to +24.9% | 11/26 |
| assembly → asuite | Find | -41.5% | -50.7% to -22.6% | 24/26 |
| assembly → asuite | Inspect | -63.3% | -63.8% to -63.0% | 26/26 |
| assembly → asuite | TXT Find 1 | +31.2% | +16.2% to +71.0% | 3/26 |
| assembly → asuite | TXT Find 2 | -68.7% | -75.7% to -61.7% | 26/26 |
| assembly → asuite | Idle PSS | -77.4% | -77.5% to -77.2% | 26/26 |
| asuite → next | First text | -82.1% | -83.1% to -79.4% | 26/26 |
| asuite → next | Text + PNG | -10.3% | -12.2% to -7.9% | 24/26 |
| asuite → next | Cached text | -37.7% | -40.1% to -36.4% | 25/26 |
| asuite → next | Page | -37.5% | -51.0% to -14.0% | 23/26 |
| asuite → next | Find | -86.7% | -91.3% to -81.6% | 26/26 |
| asuite → next | Inspect | -14.9% | -15.6% to -12.2% | 26/26 |
| asuite → next | TXT Find 1 | -88.6% | -92.2% to -84.8% | 26/26 |
| asuite → next | TXT Find 2 | -87.7% | -93.1% to -80.9% | 24/26 |
| asuite → next | Idle PSS | +21.2% | +21.0% to +21.3% | 0/26 |
| rattle → rattlesuite | First text | -43.4% | -44.0% to -43.0% | 25/26 |
| rattle → rattlesuite | Text + PNG | -43.4% | -44.0% to -42.9% | 25/26 |
| rattle → rattlesuite | Cached text | -0.6% | -6.5% to +5.2% | 14/26 |
| rattle → rattlesuite | Page | -6.3% | -28.9% to +24.9% | 15/26 |
| rattle → rattlesuite | Find | -8.7% | -28.7% to +17.8% | 15/26 |
| rattle → rattlesuite | Inspect | -43.8% | -45.6% to -43.5% | 26/26 |
| rattle → rattlesuite | TXT Find 1 | +11.2% | -20.8% to +35.8% | 9/26 |
| rattle → rattlesuite | TXT Find 2 | +6.4% | -15.0% to +41.6% | 12/26 |
| rattle → rattlesuite | Idle PSS | +1.1% | +1.0% to +1.2% | 1/26 |
| scalar → rattlesuite | First text | -42.1% | -43.5% to -41.3% | 25/26 |
| scalar → rattlesuite | Text + PNG | -42.1% | -43.5% to -41.3% | 25/26 |
| scalar → rattlesuite | Cached text | +2.8% | -0.5% to +7.4% | 9/26 |
| scalar → rattlesuite | Page | +6.0% | -8.2% to +23.0% | 7/26 |
| scalar → rattlesuite | Find | -7.5% | -33.7% to +25.1% | 15/26 |
| scalar → rattlesuite | Inspect | -42.0% | -42.8% to -40.7% | 26/26 |
| scalar → rattlesuite | TXT Find 1 | -0.7% | -21.5% to +11.9% | 13/26 |
| scalar → rattlesuite | TXT Find 2 | +1.3% | -16.5% to +17.0% | 13/26 |
| scalar → rattlesuite | Idle PSS | +0.0% | -0.1% to +0.1% | 7/26 |
