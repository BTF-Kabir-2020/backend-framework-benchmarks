<?php

use App\Http\Controllers\BenchController;
use Illuminate\Foundation\Application;
use Illuminate\Foundation\Configuration\Exceptions;
use Illuminate\Foundation\Configuration\Middleware;
use Illuminate\Support\Facades\Route;

// `using:` registers the contract routes with no URI prefix and no web/api
// middleware group. The paths are exact: /healthz, /w1/minimal,
// /w2/validate, /w3/items/{id}.
return Application::configure(basePath: dirname(__DIR__))
    ->withRouting(
        using: function () {
            Route::get('/healthz', fn () => response()->json(['status' => 'ok']));
            Route::get('/w1/minimal', fn () => response()->json(['ok' => true]));
            Route::post('/w2/validate', [BenchController::class, 'validate']);
            Route::get('/w3/items/{id}', [BenchController::class, 'showItem']);
        },
        health: '/up',
    )
    ->withMiddleware(function (Middleware $middleware) {
        //
    })
    ->withExceptions(function (Exceptions $exceptions) {
        //
    })->create();
