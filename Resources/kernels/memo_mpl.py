"""Matplotlib backend for Memo: figures appear under the code block that drew them."""
import builtins
import io

from matplotlib.backend_bases import FigureManagerBase
from matplotlib.backends.backend_agg import FigureCanvasAgg


class FigureManager(FigureManagerBase):
    @classmethod
    def pyplot_show(cls, *args, **kwargs):
        show()


class FigureCanvas(FigureCanvasAgg):
    manager_class = FigureManager


def show(*args, **kwargs):
    import matplotlib.pyplot as plt

    send = builtins.input.__globals__["send"]  # kernel.py's, reached through the input() it installed
    for number in plt.get_fignums():
        figure = plt.figure(number)
        if figure.get_axes() or figure.texts or figure.images or figure.lines:
            data = io.BytesIO()
            figure.savefig(data, format="png", dpi=160, bbox_inches="tight")
            send("image", data.getvalue())
        plt.close(figure)
