package com.hackerfinder.backend.usuarios.controller;

import com.hackerfinder.backend.usuarios.service.StatusService;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.Map;

@RestController
@RequestMapping("/api/status")
public class StatusController {

    @Autowired
    private StatusService statusService;

    @GetMapping
    public ResponseEntity<Map<String, Object>> checkStatus() {
        Map<String, Object> estado = statusService.verificarEstadoSistema();
        // Si la BD no responde se devuelve 503 para que la sonda Blackbox,
        // Nginx y las alertas de Prometheus detecten la caída
        if ("DEGRADADO".equals(estado.get("estado"))) {
            return ResponseEntity.status(HttpStatus.SERVICE_UNAVAILABLE).body(estado);
        }
        return ResponseEntity.ok(estado);
    }
}
