<?php

namespace App\Http\Controllers;

use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;

class BenchController
{
    public function validate(Request $request): JsonResponse
    {
        $payload = json_decode($request->getContent(), true);

        if (! is_array($payload) || array_is_list($payload)) {
            return $this->failed();
        }

        $id = $payload['id'] ?? null;

        // JSON 12345.0 decodes to a float in PHP; accept it when it is integral,
        // then cast so the response body stays byte-identical to the other adapters.
        if (is_float($id) && floor($id) === $id) {
            $id = (int) $id;
        }

        if (! is_int($id) || $id < 1 || $id > 1_000_000) {
            return $this->failed();
        }

        $name = $payload['name'] ?? null;

        if (! is_string($name) || mb_strlen($name) < 1 || mb_strlen($name) > 64) {
            return $this->failed();
        }

        $tags = $payload['tags'] ?? null;

        if (! is_array($tags) || ! array_is_list($tags) || count($tags) > 8) {
            return $this->failed();
        }

        $checksum = 0;

        foreach ($tags as $tag) {
            if (! is_string($tag)) {
                return $this->failed();
            }

            // Byte length, not character count: the contract is UTF-8 bytes.
            $checksum += strlen($tag);
        }

        return response()->json([
            'checksum' => $checksum,
            'id' => $id,
            'name' => $name,
            'tagCount' => count($tags),
        ]);
    }

    public function showItem(string $id): JsonResponse
    {
        if (! ctype_digit($id)) {
            return response()->json(['error' => 'not_found'], 404);
        }

        $row = DB::selectOne(
            'SELECT id, name, email, to_char(created_at AT TIME ZONE \'UTC\', \'YYYY-MM-DD"T"HH24:MI:SS"Z"\') AS created_at FROM items WHERE id = ?',
            [(int) $id]
        );

        if ($row === null) {
            return response()->json(['error' => 'not_found'], 404);
        }

        return response()->json([
            'createdAt' => $row->created_at,
            'email' => $row->email,
            'id' => (int) $row->id,
            'name' => $row->name,
        ]);
    }

    private function failed(): JsonResponse
    {
        return response()->json(['error' => 'validation_failed'], 422);
    }
}
