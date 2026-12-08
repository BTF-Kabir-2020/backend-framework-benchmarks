"""language: Python, file: urls.py, runtime: python 3.12, target: Django 5.2

The contract paths are exact and carry no trailing slash, so every pattern is
registered without one.
"""

from django.urls import path

import views

urlpatterns = [
    path("healthz", views.healthz),
    path("w1/minimal", views.w1_minimal),
    path("w2/validate", views.w2_validate),
    path("w3/items/<str:item_id>", views.w3_item),
]
